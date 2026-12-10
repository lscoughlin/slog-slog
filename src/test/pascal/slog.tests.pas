(* Exercises handle lifetimes, lazy messages, exceptions, console admission
   and scoped context across threads and fibres. *)
unit Slog.Tests;

interface

uses Blaise.Testing, Slog.Api, Slog.Log, SysUtils, DateUtils, Classes;

type
  TSlogTests = class(TTestCase)
  published
    procedure TestEnterAlias;
    procedure TestOptionalExit;
    procedure TestExitSupplierFailure;
    procedure TestCapturedMessage;
    procedure TestScopedRecords;
    procedure TestRetainedException;
    procedure TestDisabledScope;
    procedure TestLastReference;
    procedure TestHandleOwnsLogger;
    procedure TestNestedReturn;
    procedure TestExceptionUnwind;
    procedure TestLeaveFailure;
    procedure TestSupplierFailure;
    procedure TestMessageFailure;
    procedure TestConsoleThreshold;
    procedure TestContextRestoration;
    procedure TestContextOutOfOrder;
    procedure TestContextUnwind;
    procedure TestContextThreads;
    procedure TestContextFibres;
  end;

implementation

uses Async.Fibers;

type
  TRecordingLogger = class(TLogger)
  public
    Events: string;
    Last: TLogRecord;
    FailMessage, FailLeave: Boolean;
    function IsEnabled(Level: TLogLevel): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  end;

function TRecordingLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Result := Level >= llInfo;
end;

procedure TRecordingLogger.Emit(const Entry: TLogRecord);
begin
  Last := Entry;
  case Entry.Kind of
    lkMessage: Events := Events + '=' + Entry.Text;
    lkEnter: Events := Events + '>' + Entry.Text;
    lkLeave: Events := Events + '<' + Entry.Text;
  end;
  if ((Entry.Kind = lkMessage) and FailMessage) or ((Entry.Kind = lkLeave) and FailLeave) then
    raise Exception.Create('sink failed');
end;

procedure TSlogTests.TestEnterAlias;
var Logger: TRecordingLogger; Scope: TLogging; Cause: Exception; Calls: Int;
begin
  Logger := TRecordingLogger.Create('');
  Scope := Logger.At(llWarn);
  Cause := Exception.Create('reason');
  Calls := 0;
  Scope.Enter(Cause, function(): string begin Inc(Calls); Result := 'starting'; end);
  AssertEquals('immediate supplier', 1, Calls);
  AssertTrue('same kind as Log', Logger.Last.Kind = lkMessage);
  AssertTrue('same level', Logger.Last.Level = llWarn);
  AssertTrue('same cause', Logger.Last.Exception = Cause);
  Scope := nil;
  AssertEquals('enter alone', '=starting', Logger.Events);
end;

procedure TSlogTests.TestOptionalExit;
var Logger: TRecordingLogger; Scope: TLogging; Calls: Int; Value: string;
begin
  Logger := TRecordingLogger.Create('');
  Scope := Logger.At(llInfo);
  Scope.Log('plain');
  Scope := nil;
  AssertEquals('message without exit', '=plain', Logger.Events);

  Calls := 0;
  Value := 'pending';
  Scope := Logger.At(llInfo);
  Scope.OnExit(function(): string begin Inc(Calls); Result := 'superseded'; end);
  Scope.OnExit(function(): string begin Inc(Calls); Result := Value; end);
  AssertEquals('registration is lazy', 0, Calls);
  Value := 'done';
  Scope := nil;
  AssertEquals('one supplier evaluated', 1, Calls);
  AssertEquals('final value at release', '=plain<done', Logger.Events);
end;

procedure RaiseWithBrokenExit(const Logger: TLogger);
var Scope: TLogging;
begin
  Scope := Logger.At(llInfo);
  Scope.OnExit(function(): string begin raise Exception.Create('exit failed'); end);
  raise Exception.Create('work failed');
end;

procedure TSlogTests.TestExitSupplierFailure;
var Logger: TRecordingLogger; Caught: string;
begin
  Logger := TRecordingLogger.Create('');
  try
    RaiseWithBrokenExit(Logger);
  except
    on E: Exception do Caught := E.Message;
  end;
  AssertEquals('original exception', 'work failed', Caught);
  AssertEquals('no partial leave', '', Logger.Events);
end;

procedure TSlogTests.TestCapturedMessage;
var Logger: TRecordingLogger; Calls: Int; Value: string;
begin
  Logger := TRecordingLogger.Create('');
  Calls := 0;
  Value := 'parsed';
  Logger.At(llInfo).Log(function(): string
    begin
      Inc(Calls);
      Result := Value + ' input';
    end);
  AssertEquals('supplier calls', 1, Calls);
  AssertEquals('ordinary message', '=parsed input', Logger.Events);
end;

procedure TSlogTests.TestScopedRecords;
var
  Logger: TRecordingLogger;
  Scope: TLogging;
  BeforeLog, AfterLog: TInstant;
begin
  Logger := TRecordingLogger.Create('scan');
  BeforeLog := InstantNow();
  Scope := Logger.At(llWarn);
  Scope.Log('scan');
  Scope.OnExit(function(): string begin Result := 'scan'; end);
  AssertTrue('explicit message kind', Logger.Last.Kind = lkMessage);
  AssertEquals('explicit message scope', 'scan', Logger.Last.ScopeName);
  AssertEquals('explicit message text', 'scan', Logger.Last.Text);
  AssertTrue('explicit message timestamp', Logger.Last.Timestamp.Nanoseconds >= BeforeLog.Nanoseconds);
  Scope.Log(function(): string begin Result := 'read token'; end);
  AssertTrue('message kind', Logger.Last.Kind = lkMessage);
  AssertTrue('message level', Logger.Last.Level = llWarn);
  AssertEquals('message scope', 'scan', Logger.Last.ScopeName);
  AssertEquals('message text', 'read token', Logger.Last.Text);
  AssertTrue('ordinary exception', Logger.Last.Exception = nil);
  Scope := nil;
  AfterLog := InstantNow();
  AssertTrue('leave kind', Logger.Last.Kind = lkLeave);
  AssertTrue('leave level', Logger.Last.Level = llWarn);
  AssertEquals('leave scope', 'scan', Logger.Last.ScopeName);
  AssertTrue('leave timestamp', (Logger.Last.Timestamp.Nanoseconds >= BeforeLog.Nanoseconds)
    and (Logger.Last.Timestamp.Nanoseconds <= AfterLog.Nanoseconds));
end;

procedure LogFailure(const Logger: TLogger);
begin
  try
    raise EConvertError.Create('bad input');
  except
    on E: Exception do
      Logger.At(llError).Log(E, function(): string begin Result := 'parse failed'; end);
  end;
end;

procedure TSlogTests.TestRetainedException;
var
  Logger: TRecordingLogger;
  Saved: TLogRecord;
begin
  Logger := TRecordingLogger.Create('');
  LogFailure(Logger);
  Saved := Logger.Last;
  Logger.At(llInfo).Log(function(): string begin Result := 'recovered'; end);
  AssertTrue('next cause cleared', Logger.Last.Exception = nil);
  AssertEquals('unscoped message', '', Saved.ScopeName);
  AssertEquals('saved text', 'parse failed', Saved.Text);
  AssertTrue('typed cause', Saved.Exception is EConvertError);
  AssertEquals('saved cause', 'bad input', Saved.Exception.Message);
end;

procedure TSlogTests.TestDisabledScope;
var Logger: TRecordingLogger; Scope: TLogging; Calls: Int;
begin
  Logger := TRecordingLogger.Create('');
  Calls := 0;
  Scope := Logger.At(llDebug);
  Scope.Log('hidden');
  Scope.Enter(function(): string begin Inc(Calls); Result := 'hidden'; end);
  Scope.OnExit(function(): string begin Inc(Calls); Result := 'hidden'; end);
  Scope := nil;
  AssertEquals('supplier calls', 0, Calls);
  AssertEquals('filtered events', '', Logger.Events);
end;

procedure TSlogTests.TestLastReference;
var Logger: TRecordingLogger; Scope, Alias: TLogging;
begin
  Logger := TRecordingLogger.Create('');
  Scope := Logger.At(llInfo);
  Scope.Log('load');
  Scope.OnExit(function(): string begin Result := 'load'; end);
  Alias := Scope;
  Scope := nil;
  AssertEquals('alias keeps scope open', '=load', Logger.Events);
  Alias.Log(function(): string begin Result := 'row'; end);
  Alias := nil;
  AssertEquals('one leave', '=load=row<load', Logger.Events);
end;

var
  LifetimeEvents: string;

type
  TLifetimeLogger = class(TRecordingLogger)
  public
    destructor Destroy; override;
  end;

destructor TLifetimeLogger.Destroy;
begin
  LifetimeEvents := Events;
  inherited Destroy();
end;

procedure TSlogTests.TestHandleOwnsLogger;
var Logger: TLogger; Scope: TLogging;
begin
  LifetimeEvents := '';
  Logger := TLifetimeLogger.Create('');
  Scope := Logger.At(llInfo);
  Scope.Log('scope');
  Scope.OnExit(function(): string begin Result := 'scope'; end);
  Logger := nil;
  AssertEquals('logger retained', '', LifetimeEvents);
  Scope.Log(function(): string begin Result := 'still here'; end);
  Scope := nil;
  AssertEquals('logger released after leave', '=scope=still here<scope', LifetimeEvents);
  LifetimeEvents := '';
end;

procedure Inner(const Logger: TLogger);
var Scope: TLogging;
begin
  Scope := Logger.At(llInfo);
  Scope.Log('inner');
  Scope.OnExit(function(): string begin Result := 'inner'; end);
end;

procedure Outer(const Logger: TLogger);
var Scope: TLogging;
begin
  Scope := Logger.At(llInfo);
  Scope.Log('outer');
  Scope.OnExit(function(): string begin Result := 'outer'; end);
  Inner(Logger);
  Exit;
end;

procedure TSlogTests.TestNestedReturn;
var Logger: TRecordingLogger;
begin
  Logger := TRecordingLogger.Create('');
  Outer(Logger);
  AssertEquals('nested scopes', '=outer=inner<inner<outer', Logger.Events);
end;

procedure FailingWork(const Logger: TLogger);
var Scope: TLogging;
begin
  Scope := Logger.At(llInfo);
  Scope.Log('work');
  Scope.OnExit(function(): string begin Result := 'work'; end);
  raise Exception.Create('work failed');
end;

procedure TSlogTests.TestExceptionUnwind;
var Logger: TRecordingLogger; Caught: string;
begin
  Logger := TRecordingLogger.Create('');
  try
    FailingWork(Logger);
  except
    on E: Exception do Caught := E.Message;
  end;
  AssertEquals('exception', 'work failed', Caught);
  AssertEquals('unwound', '=work<work', Logger.Events);
end;

procedure TSlogTests.TestLeaveFailure;
var Logger: TRecordingLogger; Caught: string;
begin
  Logger := TRecordingLogger.Create('');
  Logger.FailLeave := True;
  try
    FailingWork(Logger);
  except
    on E: Exception do Caught := E.Message;
  end;
  AssertEquals('original exception', 'work failed', Caught);
  AssertEquals('attempted once', '=work<work', Logger.Events);
end;

procedure TSlogTests.TestSupplierFailure;
var Logger: TRecordingLogger; Caught: string;
begin
  Logger := TRecordingLogger.Create('');
  try
    Logger.At(llInfo).Log(function(): string begin raise Exception.Create('supplier failed'); end);
  except
    on E: Exception do Caught := E.Message;
  end;
  AssertEquals('supplier exception', 'supplier failed', Caught);
  AssertEquals('no partial message', '', Logger.Events);
end;

procedure TSlogTests.TestMessageFailure;
var Logger: TRecordingLogger; Caught: string;
begin
  Logger := TRecordingLogger.Create('');
  Logger.FailMessage := True;
  try
    Logger.At(llInfo).Log('open');
  except
    on E: Exception do Caught := E.Message;
  end;
  AssertEquals('message exception', 'sink failed', Caught);
  AssertEquals('failed message has no leave', '=open', Logger.Events);
end;

procedure TSlogTests.TestConsoleThreshold;
var Logger: TLogger; Calls: Int;
begin
  Logger := TConsoleLogger.Create('console', llWarn);
  Calls := 0;
  Logger.At(llInfo).Log(function(): string begin Inc(Calls); Result := 'hidden'; end);
  AssertEquals('below threshold', 0, Calls);
  Logger.At(llWarn).Log(function(): string begin Inc(Calls); Result := 'threshold'; end);
  AssertEquals('at threshold', 1, Calls);
end;

procedure TSlogTests.TestContextRestoration;
var
  Logger: TRecordingLogger;
  Scope: TLogging;
  Request, Span: TLogContext;
  Saved: TLogRecord;
  Value: string;
begin
  Logger := TRecordingLogger.Create('');
  Request := TConsoleLogger.Create('console', llWarn).Context();
  Request['trace_id'] := 'trace-a';
  Scope := Logger.At(llInfo);
  Scope.Log('parse');
  Scope.OnExit(function(): string begin Result := 'parse'; end);
  AssertEquals('message on another logger', 'trace-a', Logger.Last.Context['trace_id']);
  Span := Logger.Context();
  Span['trace_id'] := 'trace-b';
  Span['span_id'] := '';
  Scope.Log(function(): string begin Result := 'token'; end);
  Saved := Logger.Last;
  AssertTrue('empty value present', Saved.Context.TryGetValue('span_id', Value));
  AssertEquals('empty string retained', '', Value);
  Span['trace_id'] := 'trace-c';
  AssertEquals('latest binding', 'trace-c', Span['trace_id']);
  Span := nil;
  AssertEquals('outer binding restored', 'trace-a', Request['trace_id']);
  Scope := nil;
  AssertEquals('leave sees restored value', 'trace-a', Logger.Last.Context['trace_id']);
  AssertFalse('inner-only key removed', Logger.Last.Context.TryGetValue('span_id', Value));
  AssertEquals('saved record still renders', 'trace-b', Saved.Context['trace_id']);
end;

procedure TSlogTests.TestContextOutOfOrder;
var
  Logger: TRecordingLogger;
  First, Second, Alias: TLogContext;
  Value: string;
begin
  Logger := TRecordingLogger.Create('');
  First := Logger.Context();
  First['id'] := 'first';
  First['outer'] := 'outer only';
  Second := Logger.Context();
  Second['id'] := 'second';
  Alias := First;
  First := nil;
  AssertEquals('alias keeps layer alive', 'outer only', Second['outer']);
  Alias := nil;
  AssertEquals('younger binding remains', 'second', Second['id']);
  Logger.At(llInfo).Log(function(): string begin Result := 'inside'; end);
  AssertFalse('only released bindings removed', Logger.Last.Context.TryGetValue('outer', Value));
  Second := nil;
  Logger.At(llInfo).Log(function(): string begin Result := 'outside'; end);
  AssertFalse('removed value stays removed', Logger.Last.Context.TryGetValue('id', Value));
end;

procedure RaiseInsideContext(const Logger: TLogger);
var
  Context: TLogContext;
begin
  Context := Logger.Context();
  Context['id'] := 'temporary';
  raise Exception.Create('unwind');
end;

procedure TSlogTests.TestContextUnwind;
var
  Logger: TLogger;
  Request: TLogContext;
  Caught: string;
begin
  Logger := TRecordingLogger.Create('');
  Request := Logger.Context();
  Request['id'] := 'request';
  try
    RaiseInsideContext(Logger);
  except
    on E: Exception do Caught := E.Message;
  end;
  AssertEquals('exception preserved', 'unwind', Caught);
  AssertEquals('unwound context removed', 'request', Request['id']);
end;

type
  TContextThread = class(TThread)
  public
    ToRelease: TLogContext;
    Before, During: string;
    procedure Execute; override;
  end;

procedure TContextThread.Execute;
var
  Logger: TRecordingLogger;
  WorkerContext: TLogContext;
begin
  Logger := TRecordingLogger.Create('');
  Logger.At(llInfo).Log(function(): string begin Result := 'start'; end);
  Before := Logger.Last.Context['trace_id'];
  WorkerContext := Logger.Context();
  WorkerContext['trace_id'] := 'worker';
  ToRelease := nil;
  Logger.At(llInfo).Log(function(): string begin Result := 'work'; end);
  During := Logger.Last.Context['trace_id'];
end;

procedure TSlogTests.TestContextThreads;
var
  Logger: TRecordingLogger;
  Request: TLogContext;
  Worker: TContextThread;
begin
  Logger := TRecordingLogger.Create('');
  Request := Logger.Context();
  Request['trace_id'] := 'parent';
  Worker := TContextThread.Create(True);
  Worker.ToRelease := Logger.Context();
  Worker.ToRelease['trace_id'] := 'overlay';
  AssertEquals('overlay active', 'overlay', Request['trace_id']);
  Worker.Start();
  Worker.WaitFor();
  AssertEquals('new thread starts empty', '', Worker.Before);
  AssertEquals('worker renders its own value', 'worker', Worker.During);
  AssertEquals('remote release cleaned original store', 'parent', Request['trace_id']);
end;

type
  TFibreContextProbe = class
  public
    Id, Before, Resumed: string;
  end;

procedure ProbeFibreContext(Arg: Pointer);
var
  Probe: TFibreContextProbe;
  Logger: TRecordingLogger;
  Context: TLogContext;
begin
  Probe := TFibreContextProbe(Arg);
  Logger := TRecordingLogger.Create('');
  Logger.At(llInfo).Log(function(): string begin Result := 'before'; end);
  Probe.Before := Logger.Last.Context['trace_id'];
  Context := Logger.Context();
  Context['trace_id'] := Probe.Id;
  FiberYield();
  Logger.At(llInfo).Log(function(): string begin Result := 'resumed'; end);
  Probe.Resumed := Logger.Last.Context['trace_id'];
end;

procedure TSlogTests.TestContextFibres;
var
  Logger: TRecordingLogger;
  Root: TLogContext;
  First, Second: TFibreContextProbe;
  FirstTask, SecondTask: TFiberTask;
begin
  Logger := TRecordingLogger.Create('');
  Root := Logger.Context();
  Root['trace_id'] := 'root';
  First := TFibreContextProbe.Create();
  First.Id := 'first';
  Second := TFibreContextProbe.Create();
  Second.Id := 'second';
  FirstTask := SpawnFiber(@ProbeFibreContext, Pointer(First));
  SecondTask := SpawnFiber(@ProbeFibreContext, Pointer(Second));
  try
    RunScheduler();
    AssertTrue('first fibre completed', FirstTask.State = fsDone);
    AssertTrue('second fibre completed', SecondTask.State = fsDone);
    AssertEquals('first fibre starts empty', '', First.Before);
    AssertEquals('second fibre starts empty', '', Second.Before);
    AssertEquals('first fibre retains its context on resume', 'first', First.Resumed);
    AssertEquals('second fibre retains its context on resume', 'second', Second.Resumed);
    Logger.At(llInfo).Log(function(): string begin Result := 'root'; end);
    AssertEquals('root context restored', 'root', Logger.Last.Context['trace_id']);
  finally
    ResetScheduler();
  end;
end;

initialization
  RegisterTest(TSlogTests);
end.
