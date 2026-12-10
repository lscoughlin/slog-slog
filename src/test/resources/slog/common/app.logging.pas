(* Registers code configuration for the consumer examples: console diagnostics,
   progress output and an asynchronous rolling JSON Lines file. *)
unit App.Logging;
interface
implementation
uses Slog.Api, Slog.Config;
procedure Configure(const C: TSlogConfig);
begin
  C.TextLayout('human', '{level} {scope} {context.trace_id} {text}');
  C.JsonLinesLayout('structured', ['trace_id', 'span_id']);
  C.ConsoleSink('out', csStdOut);
  C.ConsoleSink('err', csStdErr);
  C.RollingFileSink('files', 'logs/compiler.jsonl', 10485760, 5);
  C.Writer('diagnostics', 'human', 'err');
  C.Writer('progress', 'human', 'out');
  C.Writer('journal', 'structured', 'files');
  C.Async('background', 'journal', 1024, qoDropNewest);
  C.SetMinimum('', llInfo);
  C.SetEmitters('', ['diagnostics']);
  C.SetMinimum('compiler.parser', llDebug);
  C.SetEmitters('compiler.parser', ['diagnostics', 'background']);
  C.SetEmitters('build.progress', ['progress']);
end;
initialization
  RegisterSlogConfig('App.Logging', @Configure);
end.
