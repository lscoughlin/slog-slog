(* Runs the same scoped logging workload for code, file and overlay consumers
   so their admission decisions and output can be compared. *)
unit App.Exercise;
interface
uses Slog.Config;
procedure Exercise(const Runtime: TSlogRuntime; Overlay: Boolean);
implementation
uses Slog.Api;
procedure Exercise(const Runtime: TSlogRuntime; Overlay: Boolean);
var Logger: TLogger; Scope: TLogging; Context: TLogContext; RootCalls, ParserCalls: Int;
begin
  Logger := Runtime.Logger();
  RootCalls := 0; ParserCalls := 0;
  Context := Logger.Context(); Context['trace_id'] := 'trace-fixture';
  Scope := Logger.At(llDebug);
  Scope.Log(function(): string begin Inc(RootCalls); Result := 'root-debug'; end);
  Scope := nil;
  Scope := Logger.At(llDebug, 'compiler.parser');
  Scope.Log(function(): string begin Inc(ParserCalls); Result := 'parser-debug'; end);
  Scope.OnExit(function(): string begin Result := 'parser-exit'; end);
  Scope := nil;
  Scope := Logger.At(llInfo, 'build.progress');
  Scope.Log(function(): string begin Result := 'progress-message'; end);
  Scope := nil;
  if Overlay then
  begin
    Scope := Logger.At(llWarn, 'compiler.parser');
    Scope.Log(function(): string begin Result := 'parser-warn'; end);
    Scope := nil;
  end;
  Context := nil;
  Runtime.Shutdown();
  WriteLn('ROOT_CALLS=', RootCalls, ' PARSER_CALLS=', ParserCalls);
  WriteLn('STDOUT_SENTINEL');
  WriteLn(StdErr, 'STDERR_SENTINEL');
end;
end.
