(* Activates the layouts, sinks and emitters reachable from resolved routes.
   Unwinds opened resources if construction or worker startup fails. *)
unit Slog.Start;

interface

uses Slog.Api, Slog.Contracts, Slog.Model;

type
  TActivationFactory = class
  public
    function OpenRolling(const Spec: TSinkSpec): TLogSink; virtual;
    function CreateAsync(const Spec: TEmitterSpec; const Inner: TLogEmitter): TLogQueue; virtual;
  end;

function ActivateSlog(const Plan: TResolvedConfig; const Factory: TActivationFactory): TLogFactory;
function BuildLogFactory(const BaseDirectory, FileName: string): TLogFactory;

implementation

uses SysUtils, Slog.Builder, Slog.Registry, Slog.Toml, Slog.Resolve, Slog.Layouts,
  Slog.Console, Slog.Rolling, Slog.Writer, Slog.Async, Slog.Runtime;

function TActivationFactory.OpenRolling(const Spec: TSinkSpec): TLogSink;
begin
  Result := TRollingFileSink.Create(Spec.Path, Spec.MaxBytes, Spec.Backups);
end;

function TActivationFactory.CreateAsync(const Spec: TEmitterSpec; const Inner: TLogEmitter): TLogQueue;
begin
  Result := TAsyncLogEmitter.Create(Inner, Spec.Capacity, Spec.Overflow);
end;

function ActivateSlog(const Plan: TResolvedConfig; const Factory: TActivationFactory): TLogFactory;
var
  Definitions: TSlogLayer;
  Layouts: array of TLogLayout;
  Sinks: TLogSinks;
  Emitters: TLogEmitters;
  Queues: TLogQueues;
  StandardStreams: array[TConsoleStream] of TConsoleSerialization;
  Layout: TLayoutSpec;
  Sink: TSinkSpec;
  Emitter: TEmitterSpec;
  Index: Int;
  Origin: string;
begin
  Definitions := Plan.Definitions;
  SetLength(Layouts, Length(Definitions.Layouts));
  SetLength(Sinks, Length(Definitions.Sinks));
  SetLength(Emitters, Length(Definitions.Emitters));
  SetLength(Queues, Length(Definitions.Emitters));
  { Validate all patterns before opening files or starting workers. }
  for Index := 0 to High(Definitions.Layouts) do
  begin
    Layout := Definitions.Layouts[Index];
    if Layout.Kind = layoutText then
      try
        Layouts[Index] := TTextLogLayout.Create(Layout.Pattern);
      except
        on E: ESlogConfig do
          raise ESlogConfig.Create(Layout.Origin + ': ' + E.Message);
      end;
  end;
  try
    for Index in Plan.LayoutOrder do
    begin
      Layout := Definitions.Layouts[Index];
      Origin := Layout.Origin;
      if Layout.Kind = layoutJsonLines then
        Layouts[Index] := TJsonLinesLogLayout.Create(Layout.ContextKeys);
    end;
    for Index in Plan.SinkOrder do
    begin
      Sink := Definitions.Sinks[Index];
      Origin := Sink.Origin;
      case Sink.Kind of
        sinkConsole:
          begin
            if StandardStreams[Sink.Stream] = nil then
              StandardStreams[Sink.Stream] := TConsoleSerialization.Create();
            Sinks[Index] := TConsoleLogSink.Create(Sink.Stream, StandardStreams[Sink.Stream]);
          end;
        sinkRollingFile: Sinks[Index] := Factory.OpenRolling(Sink);
      end;
    end;
    for Index in Plan.EmitterOrder do
    begin
      Emitter := Definitions.Emitters[Index];
      Origin := Emitter.Origin;
      case Emitter.Kind of
        emitterWriter:
          Emitters[Index] := TWriterLogEmitter.Create(Layouts[Emitter.LayoutId], Sinks[Emitter.SinkId]);
        emitterAsync:
          begin
            Queues[Index] := Factory.CreateAsync(Emitter, Emitters[Emitter.InnerId]);
            Emitters[Index] := Queues[Index];
            Queues[Index].Start();
          end;
      end;
    end;
    Result := TConfiguredLogFactory.Create(Plan, Emitters, Queues, Sinks);
  except
    on E: Exception do
    begin
      for Index in Plan.QueueOrder do
        if Queues[Index] <> nil then
          try Queues[Index].StopAndJoin(); except end;
      for Index := High(Plan.SinkOrder) downto 0 do
        if Sinks[Plan.SinkOrder[Index]] <> nil then
          try Sinks[Plan.SinkOrder[Index]].Close(); except end;
      raise ESlogOutput.Create(Origin + ': ' + E.Message);
    end;
  end;
end;

function BuildLogFactory(const BaseDirectory, FileName: string): TLogFactory;
var
  Code: TSlogLayers;
  Overlay: TSlogLayer;
  Collector: TSlogConfig;
  Plan: TResolvedConfig;
begin
  Code := CollectContributions();
  if FileName <> '' then
  begin
    Overlay := TSlogLayer.Create();
    Collector := TConfigCollector.Create(FileName, Overlay);
    LoadSlogToml(FileName, Collector);
  end;
  Plan := ResolveSlog(Code, Overlay, BaseDirectory);
  Result := ActivateSlog(Plan, TActivationFactory.Create());
end;

end.
