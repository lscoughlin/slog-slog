(* Registers an independent logger so the consumer can check startup conflicts. *)
unit App.Provider;
interface
uses Slog.Api;
implementation
type
  TFixtureLogger = class(TLogger)
    function IsEnabled(Level: TLogLevel): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  end;
  TFixtureFactory = class(TLogFactory)
    function Logger(const Name: string): TLogger; override;
  end;
function TFixtureLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Result := True;
end;
procedure TFixtureLogger.Emit(const Entry: TLogRecord);
begin
  WriteLn('first provider: ', Entry.Text);
end;
function TFixtureFactory.Logger(const Name: string): TLogger;
begin
  Result := TFixtureLogger.Create(Name);
end;
function CreateFixtureFactory(): TLogFactory;
begin
  Result := TFixtureFactory.Create();
end;
initialization
  TLogFactory.RegisterProvider('fixture', @CreateFixtureFactory);
end.
