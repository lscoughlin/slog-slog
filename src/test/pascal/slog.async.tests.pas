(* Checks queue overflow, producer wakeups, completion boundaries and worker errors. *)
unit Slog.Async.Tests;
interface
uses Blaise.Testing;
type
  TSlogAsyncTests = class(TTestCase)
  published
    procedure TestDropAndFence;
    procedure TestBlockedProducerAndFault;
    procedure TestBlockedProducerSucceeds;
  end;
implementation
uses Classes, SysUtils, Slog.Api, Slog.Context, Slog.Contracts, Slog.Async;
type
  TGateEmitter = class(TLogEmitter)
    Entered, ReleaseGate: TEvent;
    Fail: Boolean;
    Calls: Int;
    Order: string;
    Last: TLogRecord;
    constructor Create();
    procedure Emit(const Entry: TLogRecord); override;
  end;
  TFence = class(TThread)
    Queue: TAsyncLogEmitter;
    Boundary: Int64;
    Done: TEvent;
    constructor Create(Q: TAsyncLogEmitter; B: Int64);
    procedure Execute; override;
  end;
  TProducer = class(TThread)
    Queue: TAsyncLogEmitter;
    Done: TEvent;
    Failed: Boolean;
    constructor Create(Q: TAsyncLogEmitter);
    procedure Execute; override;
  end;
constructor TGateEmitter.Create();
begin
  Entered := TEvent.Create(True, False);
  ReleaseGate := TEvent.Create(True, False);
end;
procedure TGateEmitter.Emit(const Entry: TLogRecord);
begin
  Last := Entry;
  Inc(Calls);
  Order := Order + Entry.Text;
  Entered.SetEvent();
  if ReleaseGate.WaitFor(5000) <> wrSignaled then raise Exception.Create('gate timeout');
  if Fail then raise Exception.Create('deliberate fault');
end;
constructor TFence.Create(Q: TAsyncLogEmitter; B: Int64);
begin
  inherited Create(True);
  Queue := Q; Boundary := B; Done := TEvent.Create(True, False);
end;
procedure TFence.Execute;
begin
  Queue.WaitThrough(Boundary);
  Done.SetEvent();
end;
constructor TProducer.Create(Q: TAsyncLogEmitter);
begin
  inherited Create(True);
  Queue := Q;
  Done := TEvent.Create(True, False);
end;
procedure TProducer.Execute;
var E: TLogRecord;
begin
  E.Text := '3';
  try Queue.Emit(E); except on X: Exception do Failed := True; end;
  Done.SetEvent();
end;
procedure TSlogAsyncTests.TestDropAndFence;
var G: TGateEmitter; Q: TAsyncLogEmitter; E: TLogRecord; C: TLogContext; Boundary: Int64; Fence: TFence;
begin
  G := TGateEmitter.Create();
  Q := TAsyncLogEmitter.Create(G, 1, qoDropNewest);
  Q.Start();
  Fence := nil;
  try
    C := NewLogContext(); C['id'] := 'retained';
    E.Context := CaptureLogContext(); E.Exception := Exception.Create('owned'); E.Text := 'first';
    Q.Emit(E);
    AssertTrue('worker entered', G.Entered.WaitFor(2000) = wrSignaled);
    C := nil;
    E.Text := 'second'; Q.Emit(E);
    E.Text := 'dropped'; Q.Emit(E);
    AssertEquals('drop count', 1, Q.Dropped());
    Boundary := Q.CaptureBoundary();
    AssertEquals('boundary excludes drop', 2, Boundary);
    Fence := TFence.Create(Q, Boundary); Fence.Start();
    AssertTrue('fence waits for in-flight record', Fence.Done.WaitFor(100) = wrTimeout);
    G.ReleaseGate.SetEvent();
    AssertTrue('fence completes', Fence.Done.WaitFor(2000) = wrSignaled);
    Fence.WaitFor();
    Q.WaitThrough(Boundary);
    AssertEquals('delivered two', 2, G.Calls);
    AssertEquals('ordered', 'second', G.Last.Text);
    AssertEquals('retained exception', 'owned', G.Last.Exception.Message);
    AssertEquals('retained context', 'retained', G.Last.Context['id']);
  finally
    G.ReleaseGate.SetEvent();
    if Fence <> nil then Fence.WaitFor();
    Q.StopAndJoin();
  end;
end;
procedure TSlogAsyncTests.TestBlockedProducerAndFault;
var G: TGateEmitter; Q: TAsyncLogEmitter; E: TLogRecord; P: TProducer; Failed: Boolean;
begin
  G := TGateEmitter.Create(); G.Fail := True;
  Q := TAsyncLogEmitter.Create(G, 1, qoBlock); Q.Start();
  P := nil;
  try
    Q.Emit(E);
    AssertTrue('worker entered', G.Entered.WaitFor(2000) = wrSignaled);
    Q.Emit(E);
    P := TProducer.Create(Q); P.Start();
    AssertTrue('producer blocked', P.Done.WaitFor(100) = wrTimeout);
    G.ReleaseGate.SetEvent();
    AssertTrue('producer wakes', P.Done.WaitFor(2000) = wrSignaled);
    P.WaitFor();
    AssertTrue('producer sees fault', P.Failed);
    Failed := False;
    try Q.WaitThrough(Q.CaptureBoundary()); except on X: ESlogOutput do Failed := True; end;
    AssertTrue('fence sees fault', Failed);
  finally
    G.ReleaseGate.SetEvent();
    if P <> nil then P.WaitFor();
    try Q.StopAndJoin(); except on X: ESlogOutput do begin end; end;
  end;
end;
procedure TSlogAsyncTests.TestBlockedProducerSucceeds;
var G: TGateEmitter; Q: TAsyncLogEmitter; E: TLogRecord; P: TProducer;
begin
  G := TGateEmitter.Create(); Q := TAsyncLogEmitter.Create(G, 1, qoBlock); Q.Start();
  P := nil;
  try
    E.Text := '1'; Q.Emit(E);
    AssertTrue('worker entered', G.Entered.WaitFor(2000) = wrSignaled);
    E.Text := '2'; Q.Emit(E);
    P := TProducer.Create(Q); P.Start();
    AssertTrue('producer blocked', P.Done.WaitFor(100) = wrTimeout);
    G.ReleaseGate.SetEvent();
    AssertTrue('producer admitted', P.Done.WaitFor(2000) = wrSignaled);
    P.WaitFor();
    AssertTrue('no producer failure', not P.Failed);
    Q.WaitThrough(Q.CaptureBoundary());
    AssertEquals('FIFO order', '123', G.Order);
  finally
    G.ReleaseGate.SetEvent();
    if P <> nil then P.WaitFor();
    Q.StopAndJoin();
  end;
end;
initialization
  RegisterTest(TSlogAsyncTests);
end.
