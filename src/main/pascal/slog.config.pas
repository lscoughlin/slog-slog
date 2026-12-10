(* Application entry points for registering code configuration and starting a
   log factory from those contributions or a versioned TOML overlay. *)
unit Slog.Config;

interface

uses Slog.Api, Slog.Contracts;

type
  TConsoleStream = Slog.Contracts.TConsoleStream;
  TQueueOverflow = Slog.Contracts.TQueueOverflow;

  TSlogConfig = Slog.Contracts.TSlogConfig;
  TSlogConfigure = Slog.Contracts.TSlogConfigure;
  TLogFactory = Slog.Api.TLogFactory;
  TSlogConfigurationError = Slog.Contracts.ESlogConfig;
  TSlogOutputError = Slog.Contracts.ESlogOutput;

const
  csStdOut = Slog.Contracts.csStdOut;
  csStdErr = Slog.Contracts.csStdErr;
  qoBlock = Slog.Contracts.qoBlock;
  qoDropNewest = Slog.Contracts.qoDropNewest;

procedure RegisterSlogConfig(const UnitName: string; Configure: TSlogConfigure);
function StartSlog(const BaseDirectory: string): TLogFactory;
function StartSlogFromToml(const FileName: string): TLogFactory;

implementation

{ Slog.Log registers the process default for applications using this facade. }
uses SysUtils, Slog.Registry, Slog.Start, Slog.Log;

procedure RegisterSlogConfig(const UnitName: string; Configure: TSlogConfigure);
begin
  RegisterContributor(UnitName, Configure);
end;

function StartSlog(const BaseDirectory: string): TLogFactory;
begin
  Result := BuildLogFactory(BaseDirectory, '');
end;

function StartSlogFromToml(const FileName: string): TLogFactory;
var Path: string;
begin
  if FileName = '' then raise TSlogConfigurationError.Create('Expected a TOML file name');
  Path := ExpandFileName(FileName);
  Result := BuildLogFactory(ExtractFileDir(Path), Path);
end;

end.
