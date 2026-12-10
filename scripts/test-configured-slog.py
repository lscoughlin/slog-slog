#!/usr/bin/env python3
"""Exercise explicit configuration and default provider selection in fresh processes."""
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

backend = pathlib.Path(__file__).resolve().parent.parent
api = backend.parent / 'slog-api'
compiler = pathlib.Path(sys.argv[1]).resolve()
canonical = pathlib.Path(sys.argv[2]).resolve()
fixtures = backend / 'src/test/resources/slog'


def run(command, cwd, timeout=120, slogger_file=None):
    env = os.environ.copy()
    env.pop('SLOGGER_FILE', None)
    if slogger_file is not None:
        env['SLOGGER_FILE'] = str(slogger_file)
    try:
        return subprocess.run([str(x) for x in command], cwd=cwd, text=True, env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=timeout)
    except subprocess.TimeoutExpired as exc:
        raise AssertionError(f'timed out after {timeout}s: {command}: {exc}') from exc


def require(condition, message, result=None):
    if not condition:
        if result is not None:
            message += f'\nexit={result.returncode}\nstdout:\n{result.stdout}\nstderr:\n{result.stderr}'
        raise AssertionError(message)


def build(mode, root, phase):
    cache = root / ('cache-' + mode)
    cache.mkdir(exist_ok=True)
    binary = root / ('consumer-' + mode)
    command = [compiler, '--source', fixtures / mode / 'consumer.pas',
               '--output', binary, '--unit-cache', cache,
               '--unit-path', fixtures / 'common', '--unit-path', backend / 'src/main/pascal',
               '--unit-path', api / 'src/main/pascal']
    result = run(command, backend)
    require(result.returncode == 0, f'{mode} {phase} build failed', result)
    return binary


def execute(mode, binary, root):
    directory = root / mode
    directory.mkdir()
    config = directory / 'slog.toml'
    if mode == 'file':
        shutil.copyfile(canonical, config)
    elif mode == 'overlay':
        shutil.copyfile(fixtures / 'overlay/overlay.toml', config)
    arg = directory if mode == 'code' else config
    result = run([binary, arg], root, 30)
    require(result.returncode == 0, mode + ' process failed', result)
    require('ROOT_CALLS=0 PARSER_CALLS=' + ('0' if mode == 'overlay' else '1') in result.stdout,
            mode + ' supplier counts', result)
    require('STDOUT_SENTINEL' in result.stdout and 'STDERR_SENTINEL' in result.stderr,
            mode + ' post-shutdown standard streams', result)
    require(result.stdout.count('progress-message') == 1, mode + ' progress output', result)
    require('root-debug' not in result.stderr, mode + ' root debug leaked', result)
    log = directory / 'logs/compiler.jsonl'
    require(log.is_file(), mode + ' relative file destination missing', result)
    try:
        records = [json.loads(line) for line in log.read_text(encoding='utf-8').splitlines()]
    except (ValueError, OSError) as exc:
        raise AssertionError(f'{mode} invalid JSON Lines: {exc}') from exc
    texts = [record['text'] for record in records]
    expected = ['compiler.parser', 'parser-warn'] if mode == 'overlay' else [
        'compiler.parser', 'parser-debug', 'parser-exit']
    require(texts == expected, f'{mode} JSON event order: {texts}', result)
    for record in records:
        require(record['scope'] == 'compiler.parser', f'{mode} wrong scope: {record}')
        require(record.get('context', {}).get('trace_id') == 'trace-fixture', f'{mode} wrong context: {record}')
        require(bool(record.get('timestamp')), f'{mode} missing timestamp: {record}')
    for text in expected:
        require(result.stderr.count(text) == 1 if text != 'compiler.parser' else True,
                mode + ' missing or duplicated text ' + text, result)
    if mode == 'overlay':
        require('parser-debug' not in result.stderr and 'parser-exit' not in result.stderr,
                'overlay admitted debug', result)
    return [{k: v for k, v in record.items() if k != 'timestamp'} for record in records]


def check(binaries, root):
    code = execute('code', binaries['code'], root)
    file = execute('file', binaries['file'], root)
    require(code == file, f'code/file records differ:\n{code}\n{file}')
    execute('overlay', binaries['overlay'], root)
    failure = root / 'failure'
    (failure / 'logs/compiler.jsonl').mkdir(parents=True)
    result = run([binaries['code'], failure], root, 30)
    require(result.returncode != 0 and 'files' in result.stderr,
            'activation failure did not identify files sink', result)


def check_default(binaries, root):
    cwd = root / 'default'
    cwd.mkdir()
    binary = binaries['default']
    fallback = 'INFO default-info\n'
    result = run([binary], cwd)
    require(result.returncode == 0 and result.stderr == fallback, 'missing default file', result)

    def write_config(path, label):
        path.write_text(f'''version = 1
[root]
minimum = "debug"
emitters = ["queue"]
[emitters.queue]
type = "async"
inner = "writer"
capacity = 8
overflow = "block"
[emitters.writer]
type = "writer"
layout = "line"
sink = "file"
[layouts.line]
type = "text"
pattern = "{label} {{text}}"
[sinks.file]
type = "rolling_file"
path = "default.log"
max_bytes = 4096
backups = 1
''', encoding='utf-8')

    write_config(cwd / 'slogger.toml', 'cwd')
    for setting in (None, ''):
        result = run([binary], cwd, slogger_file=setting)
        require(result.returncode == 0 and not result.stderr, 'cwd startup', result)
        output = cwd / 'default.log'
        require(output.read_text() == 'cwd default-debug\ncwd default-info\n',
                'cwd file or shutdown drain', result)
        output.unlink()

    alternate = cwd / 'other' / 'app.toml'
    alternate.parent.mkdir()
    write_config(alternate, 'env')
    for setting in (alternate.relative_to(cwd), alternate):
        result = run([binary], cwd, slogger_file=setting)
        output = alternate.parent / 'default.log'
        require(result.returncode == 0 and not result.stderr and not (cwd / 'default.log').exists()
                and output.read_text() == 'env default-debug\nenv default-info\n',
                'environment selection or relative sink path', result)
        output.unlink()

    invalid = cwd / 'invalid.toml'
    invalid.write_text('version = 42\n', encoding='utf-8')
    for setting in (invalid, cwd / 'missing.toml'):
        result = run([binary], cwd, slogger_file=setting)
        require(result.returncode == 0 and str(setting) in result.stderr
                and result.stderr.endswith(fallback) and not (cwd / 'default.log').exists(),
                'invalid environment selection', result)

    result = run([binaries['conflict']], cwd, slogger_file=invalid)
    require(result.returncode == 0 and result.stdout == 'first provider: conflict\n'
            and result.stderr.splitlines() == [
                'slog-api: cannot register slog-slog: default log provider fixture is already registered'],
            'duplicate provider selection or unexpected configuration attempt', result)


def main():
    require(compiler.is_file(), f'compiler not found: {compiler}')
    require(canonical.is_file(), f'canonical TOML not found: {canonical}')
    with tempfile.TemporaryDirectory(prefix='slog-consumer-') as name:
        root = pathlib.Path(name)
        for phase in ('cold', 'warm'):
            binaries = {mode: build(mode, root, phase)
                        for mode in ('code', 'file', 'overlay', 'default', 'conflict')}
            directory = root / phase
            directory.mkdir()
            check(binaries, directory)
            check_default(binaries, directory)
    print('Configured slog consumers passed: code, file, overlay, defaults, provider conflict')


if __name__ == '__main__':
    try:
        main()
    except (AssertionError, OSError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
