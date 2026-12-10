(* Data shared between configuration and activation: definition layers, resolved
   routes, dependency order and the lifecycle operations of a queued emitter. *)
unit Slog.Model;

interface

uses Slog.Api, Slog.Contracts;

type
  TSlogStrings = array of string;
  TSlogIndices = array of Int;

  TLayoutKind = (layoutText, layoutJsonLines);
  TSinkKind = (sinkConsole, sinkRollingFile);
  TEmitterKind = (emitterWriter, emitterAsync);

  TLayoutSpec = record
    Name, Origin: string;
    Kind: TLayoutKind;
    Pattern: string;
    ContextKeys: TSlogStrings;
  end;

  TSinkSpec = record
    Name, Origin: string;
    Kind: TSinkKind;
    Stream: TConsoleStream;
    Path: string;
    MaxBytes: Int64;
    Backups: Int;
  end;

  TEmitterSpec = record
    Name, Origin: string;
    Kind: TEmitterKind;
    LayoutName, SinkName, InnerName: string;
    LayoutId, SinkId, InnerId: Int;
    Capacity: Int;
    Overflow: TQueueOverflow;
  end;

  TScopeSpec = record
    Name, Origin: string;
    HasMinimum, HasEmitters: Boolean;
    Minimum: TLogLevel;
    EmitterNames: TSlogStrings;
  end;

  TSlogLayer = class
  public
    Layouts: array of TLayoutSpec;
    Sinks: array of TSinkSpec;
    Emitters: array of TEmitterSpec;
    Scopes: array of TScopeSpec;
  end;

  TSlogLayers = array of TSlogLayer;

  TRoute = record
    Minimum: TLogLevel;
    EmitterIds: TSlogIndices;
  end;

  TResolvedConfig = class
  public
    Definitions: TSlogLayer;
    LayoutOrder, SinkOrder, EmitterOrder, QueueOrder: TSlogIndices;
    procedure Lookup(const ScopeName: string; out Route: TRoute); virtual; abstract;
  end;

  TLogQueue = class(TLogEmitter)
  public
    procedure Start(); virtual; abstract;
    function CaptureBoundary(): Int64; virtual; abstract;
    procedure WaitThrough(Boundary: Int64); virtual; abstract;
    procedure StopAndJoin(); virtual; abstract;
    function Dropped(): Int64; virtual; abstract;
  end;

  TLogEmitters = array of TLogEmitter;
  TLogSinks = array of TLogSink;
  TLogQueues = array of TLogQueue;

implementation
end.
