(* Collects named configuration callbacks. Each startup takes a snapshot and
   invokes its contributors outside the registry lock. *)
unit Slog.Registry;

interface

uses Classes, Slog.Contracts, Slog.Model;

type
  TContributor = record
    Name: string;
    Configure: TSlogConfigure;
  end;

  TContributors = array of TContributor;

  TConfigRegistry = class
  private
    FContributors: TContributors;
    FLock: TCriticalSection;
  public
    constructor Create();
    procedure RegisterUnit(const UnitName: string; Configure: TSlogConfigure);
    function Collect(): TSlogLayers;
  end;

procedure RegisterContributor(const UnitName: string; Configure: TSlogConfigure);
function CollectContributions(): TSlogLayers;

implementation

uses SysUtils, Slog.Builder;

var
  Registry: TConfigRegistry;

constructor TConfigRegistry.Create();
begin
  FLock := TCriticalSection.Create();
end;

procedure TConfigRegistry.RegisterUnit(const UnitName: string; Configure: TSlogConfigure);
var I: Int;
begin
  if (UnitName = '') or not Assigned(Configure) then
    raise ESlogConfig.Create('Expected a unit name and a configuration callback');
  FLock.Enter();
  try
    for I := 0 to High(FContributors) do
      if FContributors[I].Name = UnitName then
        raise ESlogConfig.Create('Duplicate logging contributor: ' + UnitName);
    I := Length(FContributors);
    SetLength(FContributors, I + 1);
    FContributors[I].Name := UnitName;
    FContributors[I].Configure := Configure;
  finally
    FLock.Leave();
  end;
end;

function TConfigRegistry.Collect(): TSlogLayers;
var
  Snapshot: TContributors;
  I: Int;
  Collector: TSlogConfig;
  Configure: TSlogConfigure;
begin
  FLock.Enter();
  try
    SetLength(Snapshot, Length(FContributors));
    for I := 0 to High(FContributors) do
      Snapshot[I] := FContributors[I];
  finally
    FLock.Leave();
  end;
  SetLength(Result, Length(Snapshot));
  for I := 0 to High(Snapshot) do
  begin
    Result[I] := TSlogLayer.Create();
    Collector := TConfigCollector.Create(Snapshot[I].Name, Result[I]);
    try
      Configure := Snapshot[I].Configure;
      Configure(Collector);
    except
      on E: Exception do
        raise ESlogConfig.Create(Snapshot[I].Name + ': ' + E.Message);
    end;
  end;
end;

procedure RegisterContributor(const UnitName: string; Configure: TSlogConfigure);
begin
  Registry.RegisterUnit(UnitName, Configure);
end;

function CollectContributions(): TSlogLayers;
begin
  Result := Registry.Collect();
end;

initialization
  Registry := TConfigRegistry.Create();
end.
