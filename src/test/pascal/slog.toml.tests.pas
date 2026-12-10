(* Loads complete, partial and malformed TOML fixtures through the configuration reader. *)
unit Slog.Toml.Tests;
interface
uses Blaise.Testing;
type
  TSlogTomlTests = class(TTestCase)
  published
    procedure TestCanonical;
    procedure TestInvalid;
    procedure TestPartial;
  end;
implementation
uses Classes, SysUtils, Slog.Api, Slog.Contracts, Slog.Model, Slog.Builder, Slog.Toml;
function Load(const Text: string): TSlogLayer;
var
  Lines: TStringList;
  C: TSlogConfig;
  FileName: string;
begin
  FileName := GetTempFileName(GetTempDir(), 'slog-toml-');
  try
    Lines := TStringList.Create();
    Lines.Text := Text;
    Lines.SaveToFile(FileName);
    Result := TSlogLayer.Create();
    C := TConfigCollector.Create('file', Result);
    LoadSlogToml(FileName, C);
  finally
    DeleteFile(FileName);
  end;
end;
procedure TSlogTomlTests.TestCanonical;
var L: TSlogLayer;
begin
  L := Load('version = 1'#10'[root]'#10'minimum = "info"'#10'emitters = ["diagnostics"]'#10 +
    '[scopes."compiler.parser"]'#10'minimum = "debug"'#10'emitters = ["diagnostics", "background"]'#10 +
    '[layouts.human]'#10'type = "text"'#10'pattern = "{text}"'#10 +
    '[layouts.structured]'#10'type = "json_lines"'#10'context_keys = ["trace_id", "span_id"]'#10 +
    '[sinks.err]'#10'type = "console"'#10'stream = "stderr"'#10 +
    '[sinks.files]'#10'type = "rolling_file"'#10'path = "log"'#10'max_bytes = 99'#10'backups = 2'#10 +
    '[emitters.diagnostics]'#10'type = "writer"'#10'layout = "human"'#10'sink = "err"'#10 +
    '[emitters.background]'#10'type = "async"'#10'inner = "diagnostics"'#10'capacity = 8'#10'overflow = "drop_newest"'#10);
  AssertEquals('root minimum', '', L.Scopes[0].Name);
  AssertTrue('root level', L.Scopes[0].Minimum = llInfo);
  AssertEquals('quoted dotted scope', 'compiler.parser', L.Scopes[2].Name);
  AssertEquals('ordered destination', 'background', L.Scopes[3].EmitterNames[1]);
  AssertEquals('json key', 'span_id', L.Layouts[1].ContextKeys[1]);
  AssertTrue('console', L.Sinks[0].Stream = csStdErr);
  AssertTrue('file options', (L.Sinks[1].MaxBytes = 99) and (L.Sinks[1].Backups = 2));
  AssertEquals('writer layout', 'human', L.Emitters[0].LayoutName);
  AssertTrue('queue options', (L.Emitters[1].Capacity = 8) and (L.Emitters[1].Overflow = qoDropNewest));
end;
procedure CheckInvalid(const Text, Expected: string);
var L: TSlogLayer; Caught: string;
begin
  Caught := '';
  try L := Load(Text); except on E: Exception do Caught := E.Message; end;
  if (Pos('slog-toml-', Caught) < 0) or (Pos(Expected, Caught) < 0) then
    raise Exception.Create('expected diagnostic ' + Expected + ', got ' + Caught);
end;
procedure TSlogTomlTests.TestInvalid;
begin
  CheckInvalid('version = 2', 'version');
  CheckInvalid('version = 1'#10'[root]'#10'minimun = "info"', 'root.minimun');
  CheckInvalid('version = 1'#10'[root]'#10'minimum = 2', 'root.minimum');
  CheckInvalid('version = 1'#10'[root]'#10'emitters = [1]', 'root.emitters');
  CheckInvalid('version = 1'#10'[sinks.a]'#10'type = "console"'#10'stream = "other"', 'sinks.a.stream');
  CheckInvalid('version = 1'#10'[emitters.a]'#10'type = "async"'#10'capacity = 1'#10'overflow = "block"', 'emitters.a.inner');
  CheckInvalid('version = ', 'line');
end;
procedure TSlogTomlTests.TestPartial;
var L: TSlogLayer;
begin
  L := Load('version = 1'#10'[scopes."compiler.parser"]'#10'minimum = "warn"'#10'[scopes.muted]'#10'emitters = []');
  AssertTrue('only supplied fields', Length(L.Scopes) = 2);
  AssertTrue('minimum only', L.Scopes[0].HasMinimum and not L.Scopes[0].HasEmitters);
  AssertTrue('empty list retained', L.Scopes[1].HasEmitters and (Length(L.Scopes[1].EmitterNames) = 0));
end;
initialization
  RegisterTest(TSlogTomlTests);
end.
