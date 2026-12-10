(* Starts logging from the registered application configuration and exercises it. *)
program ConsumerCode;
uses SysUtils, App.Logging, App.Exercise, Slog.Config;
var Factory: TLogFactory;
begin
  try
    Factory := StartSlog(ParamStr(1));
    Exercise(Factory, False);
  except
    on E: Exception do begin WriteLn(StdErr, 'START_FAILURE: ', E.Message); Halt(1); end;
  end;
end.
