(* Dispatches records to the configured emitters. Coordinates active writes,
   queue flush boundaries and shutdown across all destinations. *)
unit Slog.Runtime;

interface

uses Classes, Slog.Api, Slog.Contracts, Slog.Model;

type
  TRuntimeState = class
  private
    FRoutes: TResolvedConfig;
    FEmitters: TLogEmitters;
    FQueues: TLogQueues;
    FSinks: TLogSinks;
    FDispatchLock, FLifecycleLock: TCriticalSection;
    FOpen, FFenced: Boolean;
    FActive: Int;
    FIdle, FAdmission: TEvent;
    function BeginDispatch(): Boolean;
    procedure EndDispatch();
  public
    constructor Create(const Routes: TResolvedConfig; const Emitters: TLogEmitters;
      const Queues: TLogQueues; const Sinks: TLogSinks);
    function Admits(Level: TLogLevel; const ScopeName: string): Boolean;
    procedure Dispatch(const Entry: TLogRecord);
    function Dropped(const EmitterName: string): Int64;
    procedure Flush();
    procedure Shutdown();
  end;

  TConfiguredRuntime = class(TSlogRuntime)
  private
    FState: TRuntimeState;
    FLogger: TLogger;
  public
    constructor Create(const Routes: TResolvedConfig; const Emitters: TLogEmitters;
      const Queues: TLogQueues; const Sinks: TLogSinks);
    destructor Destroy; override;
    function Logger(): TLogger; override;
    function Dropped(const EmitterName: string): Int64; override;
    procedure Flush(); override;
    procedure Shutdown(); override;
  end;

implementation

uses SysUtils;

type
  TConfiguredLogger = class(TLogger)
  private
    FState: TRuntimeState;
  protected
    function IsEnabled(Level: TLogLevel): Boolean; override;
    function IsEnabledFor(Level: TLogLevel; const ScopeName: string): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  public
    constructor Create(const State: TRuntimeState);
  end;

procedure RequireSignal(const Event: TEvent);
begin
  if Event.WaitFor(High(UInt32)) <> wrSignaled then
    raise ESlogOutput.Create('Logging runtime wait failed');
end;

constructor TRuntimeState.Create(const Routes: TResolvedConfig; const Emitters: TLogEmitters;
  const Queues: TLogQueues; const Sinks: TLogSinks);
begin
  FRoutes := Routes;
  FEmitters := Emitters;
  FQueues := Queues;
  FSinks := Sinks;
  FDispatchLock := TCriticalSection.Create();
  FLifecycleLock := TCriticalSection.Create();
  FIdle := TEvent.Create(True, True);
  FAdmission := TEvent.Create(True, True);
  FOpen := True;
end;

function TRuntimeState.Admits(Level: TLogLevel; const ScopeName: string): Boolean;
var Route: TRoute;
begin
  FDispatchLock.Enter();
  try
    if not FOpen then Exit(False);
  finally
    FDispatchLock.Leave();
  end;
  FRoutes.Lookup(ScopeName, Route);
  Result := (Level >= Route.Minimum) and (Length(Route.EmitterIds) > 0);
end;

function TRuntimeState.BeginDispatch(): Boolean;
begin
  while True do
  begin
    FDispatchLock.Enter();
    try
      if not FOpen then Exit(False);
      if not FFenced then
      begin
        if FActive = 0 then FIdle.ResetEvent();
        Inc(FActive);
        Exit(True);
      end;
    finally
      FDispatchLock.Leave();
    end;
    RequireSignal(FAdmission);
  end;
end;

procedure TRuntimeState.EndDispatch();
begin
  FDispatchLock.Enter();
  try
    Dec(FActive);
    if FActive = 0 then FIdle.SetEvent();
  finally
    FDispatchLock.Leave();
  end;
end;

procedure TRuntimeState.Dispatch(const Entry: TLogRecord);
var
  Route: TRoute;
  Index: Int;
  Failure: Exception;
begin
  if not BeginDispatch() then Exit;
  try
    FRoutes.Lookup(Entry.ScopeName, Route);
    for Index in Route.EmitterIds do
      try
        FEmitters[Index].Emit(Entry);
      except
        on E: Exception do
          if Failure = nil then Failure := E;
      end;
    if Failure <> nil then raise Failure;
  finally
    EndDispatch();
  end;
end;

function TRuntimeState.Dropped(const EmitterName: string): Int64;
var Index: Int;
begin
  for Index := 0 to High(FRoutes.Definitions.Emitters) do
    if FRoutes.Definitions.Emitters[Index].Name = EmitterName then
    begin
      if FQueues[Index] <> nil then Exit(FQueues[Index].Dropped());
      Break;
    end;
  raise ESlogConfig.Create('Expected a reachable async emitter: ' + EmitterName);
end;

procedure TRuntimeState.Flush();
var
  Index, Child: Int;
  Queue: TLogQueue;
  Sink: TLogSink;
  Boundary: Int64;
  Boundaries: array of Int64;
  HasUpstream: array of Boolean;
  Failure: Exception;
begin
  FLifecycleLock.Enter();
  try
    if not FOpen then Exit;
    SetLength(Boundaries, Length(FQueues));
    SetLength(HasUpstream, Length(FQueues));
    FDispatchLock.Enter();
    try
      FFenced := True;
      FAdmission.ResetEvent();
    finally
      FDispatchLock.Leave();
    end;
    try
      RequireSignal(FIdle);
      for Index in FRoutes.QueueOrder do
        try
          Boundaries[Index] := FQueues[Index].CaptureBoundary();
        except
          on E: Exception do
            if Failure = nil then Failure := E;
        end;
    finally
      FDispatchLock.Enter();
      try
        FFenced := False;
        FAdmission.SetEvent();
      finally
        FDispatchLock.Leave();
      end;
    end;
    for Index in FRoutes.QueueOrder do
    begin
      Queue := FQueues[Index];
      try
        Boundary := Boundaries[Index];
        if HasUpstream[Index] then Boundary := Queue.CaptureBoundary();
        Queue.WaitThrough(Boundary);
      except
        on E: Exception do
          if Failure = nil then Failure := E;
      end;
      Child := FRoutes.Definitions.Emitters[Index].InnerId;
      if (Child >= 0) and (FQueues[Child] <> nil) then
        HasUpstream[Child] := True;
    end;
    for Sink in FSinks do
      if Sink <> nil then
        try
          Sink.Flush();
        except
          on E: Exception do
            if Failure = nil then Failure := E;
        end;
    if Failure <> nil then raise Failure;
  finally
    FLifecycleLock.Leave();
  end;
end;

procedure TRuntimeState.Shutdown();
var
  Index: Int;
  Sink: TLogSink;
  Failure: Exception;
begin
  FLifecycleLock.Enter();
  try
    FDispatchLock.Enter();
    try
      if not FOpen then Exit;
      FOpen := False;
      FAdmission.SetEvent();
    finally
      FDispatchLock.Leave();
    end;
    RequireSignal(FIdle);
    for Index in FRoutes.QueueOrder do
      try
        FQueues[Index].StopAndJoin();
      except
        on E: Exception do
          if Failure = nil then Failure := E;
      end;
    for Sink in FSinks do
      if Sink <> nil then
      begin
        try
          Sink.Flush();
        except
          on E: Exception do
            if Failure = nil then Failure := E;
        end;
        try
          Sink.Close();
        except
          on E: Exception do
            if Failure = nil then Failure := E;
        end;
      end;
    if Failure <> nil then raise Failure;
  finally
    FLifecycleLock.Leave();
  end;
end;

constructor TConfiguredLogger.Create(const State: TRuntimeState);
begin
  FState := State;
end;

function TConfiguredLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Result := FState.Admits(Level, '');
end;

function TConfiguredLogger.IsEnabledFor(Level: TLogLevel; const ScopeName: string): Boolean;
begin
  Result := FState.Admits(Level, ScopeName);
end;

procedure TConfiguredLogger.Emit(const Entry: TLogRecord);
begin
  FState.Dispatch(Entry);
end;

constructor TConfiguredRuntime.Create(const Routes: TResolvedConfig; const Emitters: TLogEmitters;
  const Queues: TLogQueues; const Sinks: TLogSinks);
begin
  FState := TRuntimeState.Create(Routes, Emitters, Queues, Sinks);
  FLogger := TConfiguredLogger.Create(FState);
end;

destructor TConfiguredRuntime.Destroy;
begin
  if FState <> nil then
    try
      Shutdown();
    except
      { Explicit Shutdown reports output failures. }
    end;
  inherited Destroy();
end;

function TConfiguredRuntime.Logger(): TLogger;
begin
  Result := FLogger;
end;

function TConfiguredRuntime.Dropped(const EmitterName: string): Int64;
begin
  Result := FState.Dropped(EmitterName);
end;

procedure TConfiguredRuntime.Flush();
begin
  FState.Flush();
end;

procedure TConfiguredRuntime.Shutdown();
begin
  FState.Shutdown();
end;

end.
