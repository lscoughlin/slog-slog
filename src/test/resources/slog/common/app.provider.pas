(* Registers an independent logger so the consumer can check startup conflicts. *)
unit App.Provider;
interface
uses Slog.Api;
function FixtureLogger(): TLogger;
implementation
type
  TFixtureLogger = class(TLogger)
    function IsEnabled(Level: TLogLevel): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  end;
var Logger: TLogger;
function TFixtureLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Result := True;
end;
procedure TFixtureLogger.Emit(const Entry: TLogRecord);
begin
  WriteLn('first provider: ', Entry.Text);
end;
function FixtureLogger(): TLogger;
begin
  Result := Logger;
end;
initialization
  Logger := TFixtureLogger.Create();
  RegisterDefaultLogProvider('fixture', @FixtureLogger);
end.
