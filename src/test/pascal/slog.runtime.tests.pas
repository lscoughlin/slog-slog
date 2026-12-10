(* Exercises dispatch, nested queues and concurrent flush and shutdown. *)
unit Slog.Runtime.Tests;

interface

uses Blaise.Testing;

type
  TSlogRuntimeTests = class(TTestCase)
  published
    procedure TestDispatchAndShutdown;
    procedure TestQueueOrder;
    procedure TestConcurrentFlushAndShutdown;
  end;

implementation

uses Classes, SysUtils, Slog.Api, Slog.Contracts, Slog.Model, Slog.Runtime, Slog.Async, Slog.Test.Support;

type
  TFixtureRoutes = class(TResolvedConfig)
  public
    procedure Lookup(const ScopeName: string; out Route: TRoute); override;
  end;

  TFailEmitter = class(TLogEmitter)
  public
    procedure Emit(const Entry: TLogRecord); override;
  end;

  TQueueTrace = class
  public
    Calls: string;
  end;

  TFixtureQueue = class(TLogQueue)
  public
    Name: string;
    Trace: TQueueTrace;
    Fail: Boolean;
    procedure Emit(const Entry: TLogRecord); override;
    procedure Start(); override;
    function CaptureBoundary(): Int64; override;
    procedure WaitThrough(Boundary: Int64); override;
    procedure StopAndJoin(); override;
    function Dropped(): Int64; override;
  end;

  TLifecycleThread = class(TThread)
  public
    Runtime: TLogFactory;
    Entered, FinishedCall: TEvent;
    Closing: Boolean;
    Failure: string;
    procedure Execute; override;
  end;

procedure TLifecycleThread.Execute;
begin
  Entered.SetEvent();
  try
    if Closing then Runtime.Shutdown() else Runtime.Flush();
  except
    on E: Exception do Failure := E.Message;
  end;
  FinishedCall.SetEvent();
end;

procedure TFixtureRoutes.Lookup(const ScopeName: string; out Route: TRoute);
begin
  Route.Minimum := llInfo;
  if ScopeName = 'parser' then
    Route.Minimum := llDebug;
  if ScopeName <> 'muted' then
    Route.EmitterIds := [0, 1]
  else
    Route.EmitterIds := [];
end;

procedure TFailEmitter.Emit(const Entry: TLogRecord);
begin
  raise ESlogOutput.Create('first branch failed');
end;

procedure TFixtureQueue.Start();
begin
end;

procedure TFixtureQueue.Emit(const Entry: TLogRecord);
begin
end;

function TFixtureQueue.CaptureBoundary(): Int64;
begin
  Trace.Calls := Trace.Calls + 'mark-' + Name + ';';
  Result := 1;
end;

procedure TFixtureQueue.WaitThrough(Boundary: Int64);
begin
  Trace.Calls := Trace.Calls + 'wait-' + Name + ';';
  if Fail then raise ESlogOutput.Create('worker fault: ' + Name);
end;

procedure TFixtureQueue.StopAndJoin();
begin
  Trace.Calls := Trace.Calls + 'stop-' + Name + ';';
  if Fail then raise ESlogOutput.Create('worker fault: ' + Name);
end;

function TFixtureQueue.Dropped(): Int64;
begin
  Result := 7;
end;

procedure TSlogRuntimeTests.TestDispatchAndShutdown;
var
  Routes: TFixtureRoutes;
  Emitters: TLogEmitters;
  Queues: TLogQueues;
  Sinks: TLogSinks;
  Recorder: TRecordingEmitter;
  Sink: TRecordingSink;
  Runtime: TLogFactory;
  Logger: TLogger;
  Scope: TLogging;
  Calls: Int;
  Failure: string;
begin
  Routes := TFixtureRoutes.Create();
  Recorder := TRecordingEmitter.Create();
  Sink := TRecordingSink.Create();
  Emitters := [TFailEmitter.Create(), Recorder];
  Sinks := [Sink];
  Runtime := TConfiguredLogFactory.Create(Routes, Emitters, Queues, Sinks);
  Logger := Runtime.Logger();
  Calls := 0;
  Logger.At(llDebug).Log(function(): string begin Inc(Calls); Result := 'hidden'; end);
  Runtime.Logger('muted').At(llError).Log(function(): string begin Inc(Calls); Result := 'hidden'; end);
  AssertEquals('disabled suppliers', 0, Calls);
  try
    Logger.At(llInfo).Log(function(): string begin Inc(Calls); Result := 'record'; end);
  except
    on E: ESlogOutput do Failure := E.Message;
  end;
  AssertEquals('supplier evaluated once', 1, Calls);
  AssertEquals('failure type and message', 'first branch failed', Failure);
  AssertEquals('healthy branch delivery', 'record', Recorder.Last.Text);
  Scope := Logger.At(llInfo);
  Runtime.Shutdown();
  Runtime.Shutdown();
  Scope.Log(function(): string begin Result := 'late'; end);
  Logger.At(llError).Log(function(): string begin Inc(Calls); Result := 'hidden'; end);
  AssertEquals('closed admission', 1, Calls);
  AssertEquals('closed dispatch', 1, Recorder.Calls);
  AssertEquals('exactly one close', 'flush;close;', Sink.Calls);
end;

procedure TSlogRuntimeTests.TestQueueOrder;
var
  Routes: TFixtureRoutes;
  Emitters: TLogEmitters;
  Queues: TLogQueues;
  Sinks: TLogSinks;
  First, Second, Inner: TFixtureQueue;
  Trace: TQueueTrace;
  Sink: TRecordingSink;
  Runtime: TLogFactory;
  Failure: string;
begin
  Routes := TFixtureRoutes.Create();
  Routes.Definitions := TSlogLayer.Create();
  SetLength(Routes.Definitions.Emitters, 3);
  Routes.Definitions.Emitters[0].Name := 'first';
  Routes.Definitions.Emitters[0].InnerId := 2;
  Routes.Definitions.Emitters[1].Name := 'second';
  Routes.Definitions.Emitters[1].InnerId := 2;
  Routes.Definitions.Emitters[2].Name := 'inner';
  Routes.Definitions.Emitters[2].InnerId := -1;
  Routes.QueueOrder := [0, 1, 2];
  Trace := TQueueTrace.Create();
  First := TFixtureQueue.Create();
  First.Name := 'first'; First.Trace := Trace; First.Fail := True;
  Second := TFixtureQueue.Create();
  Second.Name := 'second'; Second.Trace := Trace;
  Inner := TFixtureQueue.Create();
  Inner.Name := 'inner'; Inner.Trace := Trace;
  Sink := TRecordingSink.Create();
  Queues := [First, Second, Inner];
  Sinks := [Sink];
  Runtime := TConfiguredLogFactory.Create(Routes, Emitters, Queues, Sinks);
  AssertEquals('overflow counts', 7, Int(Runtime.Dropped('inner')));
  try Runtime.Flush(); except on E: ESlogOutput do Failure := E.Message; end;
  AssertEquals('first fault on flush', 'worker fault: first', Failure);
  AssertEquals('flush order', 'mark-first;mark-second;mark-inner;wait-first;wait-second;mark-inner;wait-inner;', Trace.Calls);
  AssertEquals('sink flushed after faults', 'flush;', Sink.Calls);
  Trace.Calls := '';
  Failure := '';
  try Runtime.Shutdown(); except on E: ESlogOutput do Failure := E.Message; end;
  Runtime.Shutdown();
  AssertEquals('first fault on shutdown', 'worker fault: first', Failure);
  AssertEquals('drain order', 'stop-first;stop-second;stop-inner;', Trace.Calls);
  AssertEquals('sink flushed and closed', 'flush;flush;close;', Sink.Calls);
end;

procedure TSlogRuntimeTests.TestConcurrentFlushAndShutdown;
var
  Routes: TFixtureRoutes;
  Emitters: TLogEmitters;
  Queues: TLogQueues;
  Sinks: TLogSinks;
  UpstreamOne, UpstreamTwo, Downstream: TLogQueue;
  Gate: TGateEmitter;
  Sink: TRecordingSink;
  Runtime: TLogFactory;
  Flusher, Closer: TLifecycleThread;
begin
  Routes := TFixtureRoutes.Create();
  Routes.Definitions := TSlogLayer.Create();
  SetLength(Routes.Definitions.Emitters, 3);
  Routes.Definitions.Emitters[0].InnerId := 2;
  Routes.Definitions.Emitters[1].InnerId := 2;
  Routes.Definitions.Emitters[2].InnerId := -1;
  Routes.QueueOrder := [0, 1, 2];
  Gate := TGateEmitter.Create();
  Downstream := TAsyncLogEmitter.Create(Gate, 4, qoBlock);
  UpstreamOne := TAsyncLogEmitter.Create(Downstream, 4, qoBlock);
  UpstreamTwo := TAsyncLogEmitter.Create(Downstream, 4, qoBlock);
  Sink := TRecordingSink.Create();
  Queues := [UpstreamOne, UpstreamTwo, Downstream];
  Emitters := [UpstreamOne, UpstreamTwo, Downstream];
  Sinks := [Sink];
  Runtime := TConfiguredLogFactory.Create(Routes, Emitters, Queues, Sinks);
  Downstream.Start();
  UpstreamOne.Start();
  UpstreamTwo.Start();
  Flusher := TLifecycleThread.Create(True);
  Flusher.Runtime := Runtime;
  Flusher.Entered := TEvent.Create(True, False);
  Flusher.FinishedCall := TEvent.Create(True, False);
  Closer := TLifecycleThread.Create(True);
  Closer.Runtime := Runtime;
  Closer.Entered := TEvent.Create(True, False);
  Closer.FinishedCall := TEvent.Create(True, False);
  Closer.Closing := True;
  try
    Runtime.Logger().At(llInfo).Log(function(): string begin Result := 'before fence'; end);
    AssertTrue('delivery in flight', Gate.Entered.WaitFor(5000) = wrSignaled);
    Flusher.Start();
    Closer.Start();
    AssertTrue('flush thread entered', Flusher.Entered.WaitFor(5000) = wrSignaled);
    AssertTrue('shutdown thread entered', Closer.Entered.WaitFor(5000) = wrSignaled);
    AssertTrue('flush waits for delivery', Flusher.FinishedCall.WaitFor(20) = wrTimeout);
    AssertTrue('shutdown waits for delivery', Closer.FinishedCall.WaitFor(20) = wrTimeout);
  finally
    Gate.Proceed.SetEvent();
    Flusher.WaitFor();
    Closer.WaitFor();
    Runtime.Shutdown();
  end;
  AssertEquals('flush succeeded', '', Flusher.Failure);
  AssertEquals('shutdown succeeded', '', Closer.Failure);
  AssertEquals('both paths delivered', 2, Gate.Calls);
  AssertTrue('one close with optional preceding flush',
    (Sink.Calls = 'flush;close;') or (Sink.Calls = 'flush;flush;close;'));
end;

initialization
  RegisterTest(TSlogRuntimeTests);
end.
