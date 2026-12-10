(* Exercises validation and startup rollback with failing file and worker factories. *)
unit Slog.Activation.Tests;

interface

uses Blaise.Testing;

type
  TSlogActivationTests = class(TTestCase)
  published
    procedure TestInvalidUnusedPattern;
    procedure TestFileOpenRollback;
    procedure TestWorkerStartRollback;
  end;

implementation

uses SysUtils, Slog.Api, Slog.Contracts, Slog.Model, Slog.Builder, Slog.Resolve, Slog.Start,
  Slog.Test.Support;

type
  TStartQueue = class(TLogQueue)
  public
    FailStart: Boolean;
    Starts, Stops: Int;
    procedure Start(); override;
    procedure StopAndJoin(); override;
    procedure Emit(const Entry: TLogRecord); override;
    function CaptureBoundary(): Int64; override;
    procedure WaitThrough(Boundary: Int64); override;
    function Dropped(): Int64; override;
  end;

  TFixtureFactory = class(TActivationFactory)
  public
    Opens, Workers: Int;
    FailOpen, FailWorker: Boolean;
    FirstSink, SecondSink: TRecordingSink;
    FirstQueue, SecondQueue: TStartQueue;
    function OpenRolling(const Spec: TSinkSpec): TLogSink; override;
    function CreateAsync(const Spec: TEmitterSpec; const Inner: TLogEmitter): TLogQueue; override;
  end;

procedure TStartQueue.Start();
begin
  Inc(Starts);
  if FailStart then raise ESlogOutput.Create('injected start failure');
end;

procedure TStartQueue.StopAndJoin();
begin
  Inc(Stops);
end;

procedure TStartQueue.Emit(const Entry: TLogRecord);
begin
end;

function TStartQueue.CaptureBoundary(): Int64;
begin
  Result := 0;
end;

procedure TStartQueue.WaitThrough(Boundary: Int64);
begin
end;

function TStartQueue.Dropped(): Int64;
begin
  Result := 0;
end;

function TFixtureFactory.OpenRolling(const Spec: TSinkSpec): TLogSink;
begin
  Inc(Opens);
  if Spec.Name = 'one' then
  begin
    FirstSink := TRecordingSink.Create();
    Result := FirstSink;
  end
  else
  begin
    if FailOpen then raise ESlogOutput.Create('injected open failure');
    SecondSink := TRecordingSink.Create();
    Result := SecondSink;
  end;
end;

function TFixtureFactory.CreateAsync(const Spec: TEmitterSpec; const Inner: TLogEmitter): TLogQueue;
begin
  Inc(Workers);
  if Spec.Name = 'inner' then
  begin
    FirstQueue := TStartQueue.Create();
    Result := FirstQueue;
  end
  else
  begin
    SecondQueue := TStartQueue.Create();
    SecondQueue.FailStart := FailWorker;
    Result := SecondQueue;
  end;
end;

function Fixture(InvalidPattern: Boolean): TResolvedConfig;
var Source: TSlogLayer; Builder: TSlogConfig; Layers: TSlogLayers;
begin
  Source := TSlogLayer.Create();
  Builder := TConfigCollector.Create('activation fixture', Source);
  Builder.TextLayout('plain', '{text}');
  if InvalidPattern then Builder.TextLayout('unused', '{unknown}');
  Builder.RollingFileSink('one', 'one.log', 100, 1);
  Builder.RollingFileSink('two', 'two.log', 100, 1);
  Builder.Writer('first', 'plain', 'one');
  Builder.Writer('second', 'plain', 'two');
  Builder.Async('inner', 'second', 1, qoBlock);
  Builder.Async('outer', 'inner', 1, qoBlock);
  Builder.SetMinimum('', llInfo);
  Builder.SetEmitters('', ['first', 'outer']);
  Layers := [Source];
  Result := ResolveSlog(Layers, nil, '.');
end;

procedure TSlogActivationTests.TestInvalidUnusedPattern;
var Factory: TFixtureFactory; Runtime: TSlogRuntime; Failure: string;
begin
  Factory := TFixtureFactory.Create();
  try Runtime := ActivateSlog(Fixture(True), Factory);
  except on E: ESlogConfig do Failure := E.Message; end;
  AssertTrue('pattern includes definition origin', Pos('layouts.unused', Failure) >= 0);
  AssertEquals('no resource opened', 0, Factory.Opens);
  AssertEquals('no worker started', 0, Factory.Workers);
end;

procedure TSlogActivationTests.TestFileOpenRollback;
var Factory: TFixtureFactory; Runtime: TSlogRuntime; Plan: TResolvedConfig; Failure: string;
begin
  Plan := Fixture(False);
  Factory := TFixtureFactory.Create();
  Factory.FailOpen := True;
  try Runtime := ActivateSlog(Plan, Factory);
  except on E: ESlogOutput do Failure := E.Message; end;
  AssertTrue('file includes definition origin', Pos('sinks.two', Failure) >= 0);
  AssertEquals('first file closed', 'close;', Factory.FirstSink.Calls);
  AssertEquals('no worker started', 0, Factory.Workers);
  Factory.FailOpen := False;
  Runtime := ActivateSlog(Plan, Factory);
  Runtime.Shutdown();
  AssertEquals('file closed after retry', 'flush;close;', Factory.SecondSink.Calls);
end;

procedure TSlogActivationTests.TestWorkerStartRollback;
var Factory: TFixtureFactory; Runtime: TSlogRuntime; Failure: string;
begin
  Factory := TFixtureFactory.Create();
  Factory.FailWorker := True;
  try Runtime := ActivateSlog(Fixture(False), Factory);
  except on E: ESlogOutput do Failure := E.Message; end;
  AssertTrue('worker includes definition origin', Pos('emitters.outer', Failure) >= 0);
  AssertEquals('started worker joined', 1, Factory.FirstQueue.Stops);
  AssertEquals('failed worker cleaned up', 1, Factory.SecondQueue.Stops);
  AssertEquals('first sink closed', 'close;', Factory.FirstSink.Calls);
  AssertEquals('second sink closed', 'close;', Factory.SecondSink.Calls);
end;

initialization
  RegisterTest(TSlogActivationTests);
end.
