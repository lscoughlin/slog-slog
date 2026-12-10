(* Starts logging from the TOML file passed on the command line and exercises it. *)
program ConsumerFile;
uses SysUtils, App.Exercise, Slog.Config;
var Factory: TLogFactory;
begin
  try
    Factory := StartSlogFromToml(ParamStr(1));
    Exercise(Factory, False);
  except
    on E: Exception do begin WriteLn(StdErr, 'START_FAILURE: ', E.Message); Halt(1); end;
  end;
end.
