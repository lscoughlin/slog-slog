(* Shared contracts for configuration callbacks, runtime operations and the
   emitters, layouts and sinks that deliver records. *)
unit Slog.Contracts;

interface

uses Slog.Api, SysUtils;

type
  TConsoleStream = (csStdOut, csStdErr);
  TQueueOverflow = (qoBlock, qoDropNewest);
  ESlogConfig = class(Exception);
  ESlogOutput = class(Exception);

  TLogLayout = class
  public
    function Render(const Entry: TLogRecord): string; virtual; abstract;
  end;

  TLogSink = class
  public
    procedure WriteLine(const Line: string); virtual; abstract;
    procedure Flush(); virtual; abstract;
    procedure Close(); virtual; abstract;
  end;

  TLogEmitter = class
  public
    procedure Emit(const Entry: TLogRecord); virtual; abstract;
  end;

  TSlogConfig = class
  public
    procedure TextLayout(const Name, Pattern: string); virtual; abstract;
    procedure JsonLinesLayout(const Name: string; const ContextKeys: array of string); virtual; abstract;
    procedure ConsoleSink(const Name: string; Stream: TConsoleStream); virtual; abstract;
    procedure RollingFileSink(const Name, Path: string; MaxBytes: Int64; Backups: Int); virtual; abstract;
    procedure Writer(const Name, LayoutName, SinkName: string); virtual; abstract;
    procedure Async(const Name, InnerEmitter: string; Capacity: Int; Overflow: TQueueOverflow); virtual; abstract;
    procedure SetMinimum(const Scope: string; Level: TLogLevel); virtual; abstract;
    procedure SetEmitters(const Scope: string; const Names: array of string); virtual; abstract;
  end;

  TSlogConfigure = procedure(const Config: TSlogConfig);

  TSlogRuntime = class
  public
    function Logger(): TLogger; virtual; abstract;
    procedure Flush(); virtual; abstract;
    procedure Shutdown(); virtual; abstract;
    function Dropped(const EmitterName: string): Int64; virtual; abstract;
  end;

implementation
end.
