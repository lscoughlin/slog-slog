(* Queues records for a worker that calls an inner emitter. Tracks accepted
   and completed records for flush, overflow drops and worker failures. *)
unit Slog.Async;
interface
uses Classes, SysUtils, Generics.Collections, Slog.Api, Slog.Contracts, Slog.Model;
type
  TAsyncLogEmitter = class;
  TAsyncWorker = class(TThread)
  private
    FOwner: Pointer;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TAsyncLogEmitter);
  end;
  TQueuedRecord = record
    Entry: TLogRecord;
    Sequence: Int64;
  end;
  TAsyncLogEmitter = class(TLogQueue)
  private
    FInner: TLogEmitter;
    FCapacity: Int;
    FOverflow: TQueueOverflow;
    FLock, FJoinLock: TCriticalSection;
    FWaiters: TList<TEvent>;
    FStartedEvent: TEvent;
    FWorker: TAsyncWorker;
    FItems: array of TQueuedRecord;
    FHead, FCount: Int;
    FAccepted, FCompleted, FDropped, FLost: Int64;
    FStarted, FClosing, FJoined: Boolean;
    FFault: string;
    procedure Work();
    procedure CheckFault();
    procedure RecordFault(const Failure: Exception; InFlight: Int);
    procedure SignalChange();
    procedure WaitForChange(var Event: TEvent);
  public
    constructor Create(const Inner: TLogEmitter; Capacity: Int; Overflow: TQueueOverflow);
    destructor Destroy; override;
    procedure Start(); override;
    procedure Emit(const Entry: TLogRecord); override;
    function CaptureBoundary(): Int64; override;
    procedure WaitThrough(Boundary: Int64); override;
    procedure StopAndJoin(); override;
    function Dropped(): Int64; override;
  end;
implementation
constructor TAsyncWorker.Create(Owner: TAsyncLogEmitter);
begin
  inherited Create(True);
  FOwner := Pointer(Owner);
end;
procedure TAsyncWorker.Execute;
begin
  try
    TAsyncLogEmitter(FOwner).Work();
  except
    on E: Exception do TAsyncLogEmitter(FOwner).RecordFault(E, 0);
  end;
end;
constructor TAsyncLogEmitter.Create(const Inner: TLogEmitter; Capacity: Int; Overflow: TQueueOverflow);
begin
  if (Inner = nil) or (Capacity < 1) then raise ESlogConfig.Create('Invalid async emitter');
  FInner := Inner;
  FCapacity := Capacity;
  FOverflow := Overflow;
  FLock := TCriticalSection.Create();
  FJoinLock := TCriticalSection.Create();
  FWaiters := TList<TEvent>.Create();
  FStartedEvent := TEvent.Create(True, False);
  SetLength(FItems, Capacity);
end;
destructor TAsyncLogEmitter.Destroy;
begin
  try StopAndJoin(); except end;
  inherited Destroy();
end;
procedure TAsyncLogEmitter.CheckFault();
begin
  if FFault <> '' then
    raise ESlogOutput.Create('Async emitter failed: ' + FFault + '; lost ' + IntToStr(FLost) + ' records');
end;
{ Both methods are called with FLock held. Register a private event before
  unlocking so a signal between registration and parking remains visible. }
procedure TAsyncLogEmitter.SignalChange();
var I: Int;
begin
  for I := 0 to FWaiters.Count - 1 do
    FWaiters[I].SetEvent();
end;

procedure TAsyncLogEmitter.WaitForChange(var Event: TEvent);
begin
  if Event = nil then Event := TEvent.Create(False, False)
  else Event.ResetEvent();
  FWaiters.Add(Event);
  FLock.Leave();
  try
    if Event.WaitFor(High(UInt32)) <> wrSignaled then
      raise ESlogOutput.Create('Async emitter wait failed');
  finally
    FLock.Enter();
    FWaiters.Delete(FWaiters.IndexOf(Event));
  end;
end;

procedure TAsyncLogEmitter.RecordFault(const Failure: Exception; InFlight: Int);
begin
  FLock.Enter();
  try
    FFault := Failure.ClassName + ': ' + Failure.Message;
    FLost := Int64(FCount) + InFlight;
    FClosing := True;
    SignalChange();
  finally
    FLock.Leave();
  end;
end;

procedure TAsyncLogEmitter.Start();
begin
  FLock.Enter();
  try
    if FStarted or FClosing then raise ESlogOutput.Create('Async emitter cannot be started');
    FWorker := TAsyncWorker.Create(Self);
    FStarted := True;
    FWorker.Start();
  finally
    FLock.Leave();
  end;
  if FStartedEvent.WaitFor(5000) <> wrSignaled then
  begin
    FLock.Enter();
    try
      FClosing := True;
      FFault := 'worker did not start';
      SignalChange();
    finally FLock.Leave(); end;
    raise ESlogOutput.Create('Async worker did not start');
  end;
end;
procedure TAsyncLogEmitter.Emit(const Entry: TLogRecord);
var Index: Int; Event: TEvent;
begin
  while True do
  begin
    FLock.Enter();
    try
      CheckFault();
      if not FStarted or FClosing then raise ESlogOutput.Create('Async emitter is not accepting records');
      if FCount < FCapacity then
      begin
        Index := (FHead + FCount) mod FCapacity;
        if FAccepted = High(Int64) then raise ESlogOutput.Create('Async sequence exhausted');
        FAccepted := FAccepted + 1;
        FItems[Index].Entry := Entry;
        FItems[Index].Sequence := FAccepted;
        FCount := FCount + 1;
        SignalChange();
        Exit;
      end;
      if FOverflow = qoDropNewest then
      begin
        FDropped := FDropped + 1;
        Exit;
      end;
      WaitForChange(Event);
    finally FLock.Leave(); end;
  end;
end;
procedure TAsyncLogEmitter.Work();
var Item: TQueuedRecord; Empty: TLogRecord; HaveItem: Boolean; Event: TEvent;
begin
  FStartedEvent.SetEvent();
  while True do
  begin
    HaveItem := False;
    FLock.Enter();
    try
      if FCount > 0 then
      begin
        Item := FItems[FHead];
        FItems[FHead].Entry := Empty;
        FHead := (FHead + 1) mod FCapacity;
        FCount := FCount - 1;
        HaveItem := True;
        SignalChange();
      end
      else if FClosing then Exit
      else WaitForChange(Event);
    finally FLock.Leave(); end;
    if not HaveItem then Continue;
    try
      FInner.Emit(Item.Entry);
    except
      on E: Exception do
      begin
        RecordFault(E, 1);
        Exit;
      end;
    end;
    FLock.Enter();
    try
      FCompleted := Item.Sequence;
      SignalChange();
    finally FLock.Leave(); end;
  end;
end;
function TAsyncLogEmitter.CaptureBoundary(): Int64;
begin
  FLock.Enter();
  try CheckFault(); Result := FAccepted; finally FLock.Leave(); end;
end;
procedure TAsyncLogEmitter.WaitThrough(Boundary: Int64);
var Event: TEvent;
begin
  while True do
  begin
    FLock.Enter();
    try
      CheckFault();
      if FCompleted >= Boundary then Exit;
      if FJoined then raise ESlogOutput.Create('Async emitter stopped before boundary');
      WaitForChange(Event);
    finally FLock.Leave(); end;
  end;
end;
procedure TAsyncLogEmitter.StopAndJoin();
begin
  if (FJoinLock = nil) or (FWaiters = nil) then Exit;
  FJoinLock.Enter();
  try
    FLock.Enter();
    try
      FClosing := True;
      SignalChange();
    finally FLock.Leave(); end;
    if not FJoined then
    begin
      if FWorker <> nil then FWorker.WaitFor();
      FLock.Enter();
      try FJoined := True; SignalChange(); finally FLock.Leave(); end;
    end;
    FLock.Enter();
    try CheckFault(); finally FLock.Leave(); end;
  finally FJoinLock.Leave(); end;
end;
function TAsyncLogEmitter.Dropped(): Int64;
begin
  FLock.Enter();
  try Result := FDropped; finally FLock.Leave(); end;
end;
end.
