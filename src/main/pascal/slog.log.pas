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
    constructor Create(Minimum: TLogLevel);
  end;

implementation

uses SysUtils, Slog.Contracts, Slog.Start;

var
  StartupRuntime: TSlogRuntime;

function CreateDefaultLogger(): TLogger;
var FileName: string;
begin
  FileName := GetEnvironmentVariable('SLOGGER_FILE');
  if FileName = '' then
  begin
    FileName := 'slogger.toml';
    if not FileExists(FileName) then Exit(TConsoleLogger.Create(llInfo));
  end;
  try
    FileName := ExpandFileName(FileName);
    StartupRuntime := BuildRuntime(ExtractFileDir(FileName), FileName);
    Result := StartupRuntime.Logger();
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'slog-slog: cannot configure default logger from ', FileName,
        ': ', E.Message, '. Using the info-level console logger.');
      Result := TConsoleLogger.Create(llInfo);
    end;
  end;
end;

constructor TConsoleLogger.Create(Minimum: TLogLevel);
begin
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
  RegisterDefaultLogProvider('slog-slog', @CreateDefaultLogger);

end.
