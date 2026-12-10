(* Applies a TOML overlay to the registered code configuration and exercises it. *)
program ConsumerOverlay;
uses SysUtils, App.Logging, App.Exercise, Slog.Config;
var Factory: TLogFactory;
begin
  try
    Factory := StartSlogFromToml(ParamStr(1));
    Exercise(Factory, True);
  except
    on E: Exception do begin WriteLn(StdErr, 'START_FAILURE: ', E.Message); Halt(1); end;
  end;
end.
