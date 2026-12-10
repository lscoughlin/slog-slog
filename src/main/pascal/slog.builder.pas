(* Records one contributor's layout, sink, emitter and scope declarations in a
   configuration layer, preserving its origin for diagnostics. *)
unit Slog.Builder;

interface

uses Slog.Api, Slog.Contracts, Slog.Model;

type
  TConfigCollector = class(TSlogConfig)
  private
    FOrigin: string;
    FLayer: TSlogLayer;
  public
    constructor Create(const Origin: string; const Layer: TSlogLayer);
    procedure TextLayout(const Name, Pattern: string); override;
    procedure JsonLinesLayout(const Name: string; const ContextKeys: array of string); override;
    procedure ConsoleSink(const Name: string; Stream: TConsoleStream); override;
    procedure RollingFileSink(const Name, Path: string; MaxBytes: Int64; Backups: Int); override;
    procedure Writer(const Name, LayoutName, SinkName: string); override;
    procedure Async(const Name, InnerEmitter: string; Capacity: Int; Overflow: TQueueOverflow); override;
    procedure SetMinimum(const Scope: string; Level: TLogLevel); override;
    procedure SetEmitters(const Scope: string; const Names: array of string); override;
  end;

implementation

constructor TConfigCollector.Create(const Origin: string; const Layer: TSlogLayer);
begin
  FOrigin := Origin;
  FLayer := Layer;
end;

function CopyStrings(const Values: array of string): TSlogStrings;
var I: Int;
begin
  SetLength(Result, Length(Values));
  for I := 0 to High(Values) do
    Result[I] := Values[I];
end;

procedure TConfigCollector.TextLayout(const Name, Pattern: string);
var Item: TLayoutSpec; Index: Int;
begin
  Item.Name := Name;
  Item.Origin := FOrigin + ' layouts.' + Name;
  Item.Kind := layoutText;
  Item.Pattern := Pattern;
  Index := Length(FLayer.Layouts);
  SetLength(FLayer.Layouts, Index + 1);
  FLayer.Layouts[Index] := Item;
end;

procedure TConfigCollector.JsonLinesLayout(const Name: string; const ContextKeys: array of string);
var Item: TLayoutSpec; Index: Int;
begin
  Item.Name := Name;
  Item.Origin := FOrigin + ' layouts.' + Name;
  Item.Kind := layoutJsonLines;
  Item.ContextKeys := CopyStrings(ContextKeys);
  Index := Length(FLayer.Layouts);
  SetLength(FLayer.Layouts, Index + 1);
  FLayer.Layouts[Index] := Item;
end;

procedure TConfigCollector.ConsoleSink(const Name: string; Stream: TConsoleStream);
var Item: TSinkSpec; Index: Int;
begin
  Item.Name := Name;
  Item.Origin := FOrigin + ' sinks.' + Name;
  Item.Kind := sinkConsole;
  Item.Stream := Stream;
  Index := Length(FLayer.Sinks);
  SetLength(FLayer.Sinks, Index + 1);
  FLayer.Sinks[Index] := Item;
end;

procedure TConfigCollector.RollingFileSink(const Name, Path: string; MaxBytes: Int64; Backups: Int);
var Item: TSinkSpec; Index: Int;
begin
  Item.Name := Name;
  Item.Origin := FOrigin + ' sinks.' + Name;
  Item.Kind := sinkRollingFile;
  Item.Path := Path;
  Item.MaxBytes := MaxBytes;
  Item.Backups := Backups;
  Index := Length(FLayer.Sinks);
  SetLength(FLayer.Sinks, Index + 1);
  FLayer.Sinks[Index] := Item;
end;

procedure TConfigCollector.Writer(const Name, LayoutName, SinkName: string);
var Item: TEmitterSpec; Index: Int;
begin
  Item.Name := Name;
  Item.Origin := FOrigin + ' emitters.' + Name;
  Item.Kind := emitterWriter;
  Item.LayoutName := LayoutName;
  Item.SinkName := SinkName;
  Index := Length(FLayer.Emitters);
  SetLength(FLayer.Emitters, Index + 1);
  FLayer.Emitters[Index] := Item;
end;

procedure TConfigCollector.Async(const Name, InnerEmitter: string; Capacity: Int; Overflow: TQueueOverflow);
var Item: TEmitterSpec; Index: Int;
begin
  Item.Name := Name;
  Item.Origin := FOrigin + ' emitters.' + Name;
  Item.Kind := emitterAsync;
  Item.InnerName := InnerEmitter;
  Item.Capacity := Capacity;
  Item.Overflow := Overflow;
  Index := Length(FLayer.Emitters);
  SetLength(FLayer.Emitters, Index + 1);
  FLayer.Emitters[Index] := Item;
end;

procedure TConfigCollector.SetMinimum(const Scope: string; Level: TLogLevel);
var Item: TScopeSpec; Index: Int;
begin
  Item.Name := Scope;
  Item.Origin := FOrigin;
  Item.HasMinimum := True;
  Item.HasEmitters := False;
  Item.Minimum := Level;
  Index := Length(FLayer.Scopes);
  SetLength(FLayer.Scopes, Index + 1);
  FLayer.Scopes[Index] := Item;
end;

procedure TConfigCollector.SetEmitters(const Scope: string; const Names: array of string);
var Item: TScopeSpec; Index: Int;
begin
  Item.Name := Scope;
  Item.Origin := FOrigin;
  Item.HasMinimum := False;
  Item.HasEmitters := True;
  Item.EmitterNames := CopyStrings(Names);
  Index := Length(FLayer.Scopes);
  SetLength(FLayer.Scopes, Index + 1);
  FLayer.Scopes[Index] := Item;
end;

end.
