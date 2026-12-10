(* Registers the slog-slog provider and selects its startup configuration.
   The synchronous console logger also works as an explicit stderr destination. *)
unit Slog.Log;

interface

uses Slog.Api;

type
  TConsoleLogger = class(TLogger)
  private
    FMinimum: TLogLevel;
  protected
    function IsEnabled(Level: TLogLevel): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  public
    constructor Create(const AName: string; Minimum: TLogLevel);
  end;

implementation

uses SysUtils, Slog.Start;

type
  TConsoleLogFactory = class(TLogFactory)
  private
    FRoot: TLogger;
  public
    constructor Create();
    function Logger(const Name: string = ''): TLogger; override;
  end;

constructor TConsoleLogFactory.Create();
begin
  FRoot := TConsoleLogger.Create('', llInfo);
end;

function TConsoleLogFactory.Logger(const Name: string): TLogger;
begin
  if Name = '' then Exit(FRoot);
  Result := TConsoleLogger.Create(Name, llInfo);
end;

function CreateDefaultFactory(): TLogFactory;
var FileName: string;
begin
  FileName := GetEnvironmentVariable('SLOGGER_FILE');
  if FileName = '' then
  begin
    FileName := 'slogger.toml';
    if not FileExists(FileName) then Exit(TConsoleLogFactory.Create());
  end;
  try
    FileName := ExpandFileName(FileName);
    Result := BuildLogFactory(ExtractFileDir(FileName), FileName);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'slog-slog: cannot configure default logger from ', FileName,
        ': ', E.Message, '. Using the info-level console logger.');
      Result := TConsoleLogFactory.Create();
    end;
  end;
end;

constructor TConsoleLogger.Create(const AName: string; Minimum: TLogLevel);
begin
  inherited Create(AName);
  FMinimum := Minimum;
end;

function TConsoleLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Result := Level >= FMinimum;
end;

procedure TConsoleLogger.Emit(const Entry: TLogRecord);
const
  Levels: array[TLogLevel] of string = ('TRACE', 'DEBUG', 'INFO', 'WARN', 'ERROR');
  Prefixes: array[TLogKind] of string = ('', '> ', '< ');
var
  Line: string;
begin
  Line := Levels[Entry.Level] + ' ' + Prefixes[Entry.Kind] + Entry.Text;
  if Entry.Exception <> nil then
    Line := Line + ' (' + Entry.Exception.ClassName + ': ' + Entry.Exception.Message + ')';
  WriteLn(StdErr, Line);
end;

initialization
  TLogFactory.RegisterProvider('slog-slog', @CreateDefaultFactory);

end.
