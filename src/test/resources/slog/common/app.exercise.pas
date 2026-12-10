(* Runs the same scoped logging workload for code, file and overlay consumers
   so their admission decisions and output can be compared. *)
unit App.Exercise;
interface
uses Slog.Config;
procedure Exercise(const Factory: TLogFactory; Overlay: Boolean);
implementation
uses Slog.Api;
procedure Exercise(const Factory: TLogFactory; Overlay: Boolean);
var Logger, Parser: TLogger; Scope: TLogging; Context: TLogContext; RootCalls, ParserCalls: Int;
begin
  Logger := Factory.Logger();
  Parser := Factory.Logger('compiler.parser');
  RootCalls := 0; ParserCalls := 0;
  Context := Logger.Context(); Context['trace_id'] := 'trace-fixture';
  Scope := Logger.At(llDebug);
  Scope.Log(function(): string begin Inc(RootCalls); Result := 'root-debug'; end);
  Scope := nil;
  Scope := Parser.At(llDebug);
  Scope.Log(function(): string begin Inc(ParserCalls); Result := 'parser-debug'; end);
  Scope.OnExit(function(): string begin Result := 'parser-exit'; end);
  Scope := nil;
  Scope := Factory.Logger('build.progress').At(llInfo);
  Scope.Log(function(): string begin Result := 'progress-message'; end);
  Scope := nil;
  if Overlay then
  begin
    Scope := Parser.At(llWarn);
    Scope.Log(function(): string begin Result := 'parser-warn'; end);
    Scope := nil;
  end;
  Context := nil;
  Factory.Shutdown();
  WriteLn('ROOT_CALLS=', RootCalls, ' PARSER_CALLS=', ParserCalls);
  WriteLn('STDOUT_SENTINEL');
  WriteLn(StdErr, 'STDERR_SENTINEL');
end;
end.
