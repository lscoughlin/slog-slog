(* Uses the backend's startup registration through its configuration facade. *)
program ConsumerDefault;
uses Slog.Config, Slog.Api;
var Logger: TLogger; Factory: TLogFactory;
begin
  Factory := TLogFactory.Current();
  if Factory = nil then Halt(4);
  Logger := Factory.Logger();
  if Logger = nil then Halt(1);
  if DefaultLogger() <> Logger then Halt(2);
  Logger := DefaultLogger('compiler.parser');
  if Logger.Name <> 'compiler.parser' then Halt(3);
  Logger.At(llDebug).Log(function(): string begin Result := 'default-debug'; end);
  Logger.At(llInfo).Log(function(): string begin Result := 'default-info'; end);
end.
