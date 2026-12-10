(* Checks admission calls and the records produced by named, unnamed and
   disabled handles, including loggers with a level-only filter. *)
unit Slog.Admission.Tests;

interface

uses Blaise.Testing, Slog.Api;

type
  TSlogAdmissionTests = class(TTestCase)
  published
    procedure TestScopeAdmission;
    procedure TestTextLog;
    procedure TestFormattedLog;
    procedure TestNamedEmptyAndExit;
    procedure TestLegacyHook;
  end;

implementation

uses SysUtils;

type
  TAdmissionLogger = class(TLogger)
  public
    Checks: Int;
    CheckedScope: string;
    Events: string;
    Last: TLogRecord;
    function IsEnabled(Level: TLogLevel): Boolean; override;
    function IsEnabledFor(Level: TLogLevel; const ScopeName: string): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  end;

  TLegacyLogger = class(TLogger)
  public
    Checks, Emissions: Int;
    function IsEnabled(Level: TLogLevel): Boolean; override;
    procedure Emit(const Entry: TLogRecord); override;
  end;

function TAdmissionLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Result := Level >= llInfo;
end;

function TAdmissionLogger.IsEnabledFor(Level: TLogLevel; const ScopeName: string): Boolean;
begin
  Inc(Checks);
  CheckedScope := ScopeName;
  if ScopeName = 'muted' then
    Result := False
  else if ScopeName = 'compiler.parser' then
    Result := Level >= llDebug
  else
    Result := IsEnabled(Level);
end;

procedure TAdmissionLogger.Emit(const Entry: TLogRecord);
begin
  Last := Entry;
  case Entry.Kind of
    lkEnter: Events := Events + '>' + Entry.Text;
    lkMessage: Events := Events + '=' + Entry.Text;
    lkLeave: Events := Events + '<' + Entry.Text;
  end;
end;

function TLegacyLogger.IsEnabled(Level: TLogLevel): Boolean;
begin
  Inc(Checks);
  Result := Level >= llInfo;
end;

procedure TLegacyLogger.Emit(const Entry: TLogRecord);
begin
  Inc(Emissions);
end;

procedure TSlogAdmissionTests.TestScopeAdmission;
var Logger: TAdmissionLogger; Scope: TLogging; Calls: Int; Context: TLogContext;
begin
  Logger := TAdmissionLogger.Create('');
  Calls := 0;
  Scope := Logger.At(llDebug);
  AssertEquals('unnamed checked once', 1, Logger.Checks);
  AssertEquals('unnamed key', '', Logger.CheckedScope);
  Scope.Log(function(): string begin Inc(Calls); Result := 'hidden'; end);
  Logger := TAdmissionLogger.Create('muted');
  Scope := Logger.At(llError);
  AssertEquals('muted checked once', 1, Logger.Checks);
  AssertEquals('muted key', 'muted', Logger.CheckedScope);
  Scope.Enter(function(): string begin Inc(Calls); Result := 'hidden'; end);
  Scope.OnExit(function(): string begin Inc(Calls); Result := 'hidden'; end);
  Scope := nil;
  AssertEquals('disabled suppliers', 0, Calls);
  AssertEquals('disabled events', '', Logger.Events);

  Context := Logger.Context();
  Context['trace'] := 'abc';
  Logger := TAdmissionLogger.Create('compiler.parser');
  Scope := Logger.At(llDebug);
  AssertEquals('child checked once', 1, Logger.Checks);
  AssertEquals('child key', 'compiler.parser', Logger.CheckedScope);
  AssertEquals('selecting a route is silent', '', Logger.Events);
  Scope.Enter(function(): string begin Inc(Calls); Result := 'token'; end);
  AssertEquals('message supplier once', 1, Calls);
  AssertTrue('plain Enter is message', Logger.Last.Kind = lkMessage);
  AssertEquals('message context', 'abc', Logger.Last.Context['trace']);
  Scope := nil;
  AssertEquals('no unregistered leave', '=token', Logger.Events);
end;

procedure TSlogAdmissionTests.TestTextLog;
var Logger: TAdmissionLogger; Cause: Exception;
begin
  Logger := TAdmissionLogger.Create('');
  Logger.At(llDebug).Log('hidden');
  Logger.At(llInfo).Log('checkout');
  AssertEquals('exactly one message', '=checkout', Logger.Events);
  AssertTrue('ordinary message', Logger.Last.Kind = lkMessage);
  AssertEquals('root scope', '', Logger.Last.ScopeName);
  Cause := Exception.Create('declined');
  Logger.At(llError).Log(Cause, '100% literal');
  AssertEquals('verbatim text', '100% literal', Logger.Last.Text);
  AssertTrue('same cause', Logger.Last.Exception = Cause);
end;

procedure TSlogAdmissionTests.TestFormattedLog;
var Logger: TAdmissionLogger; Scope: TLogging; Cause: Exception;
begin
  Logger := TAdmissionLogger.Create('');
  Logger.At(llDebug).Log('hidden %s', ['detail']);
  AssertEquals('disabled handle is silent', '', Logger.Events);

  Scope := Logger.At(llInfo);
  Scope.Log('message %s:%s', ['one', 2]);
  AssertEquals('mixed arguments in one message', '=message one:2', Logger.Events);
  Cause := Exception.Create('test cause');
  Scope.Log(Cause, 'progress 100%%', []);
  AssertEquals('empty argument list', 'progress 100%', Logger.Last.Text);
  AssertTrue('attached exception', Logger.Last.Exception = Cause);
  AssertEquals('one admission check per handle', 2, Logger.Checks);
end;

procedure TSlogAdmissionTests.TestNamedEmptyAndExit;
var Logger: TAdmissionLogger; Scope: TLogging; Calls: Int;
begin
  Logger := TAdmissionLogger.Create('');
  Calls := 0;
  Scope := Logger.At(llInfo);
  AssertEquals('empty named checked once', 1, Logger.Checks);
  AssertEquals('empty scope is silent', '', Logger.Events);
  Scope.OnExit(function(): string begin Inc(Calls); Result := 'done'; end);
  AssertEquals('exit lazy', 0, Calls);
  Scope := nil;
  AssertEquals('exit evaluated', 1, Calls);
  AssertEquals('registered leave', '<done', Logger.Events);
end;

procedure TSlogAdmissionTests.TestLegacyHook;
var Logger: TLegacyLogger; Scope: TLogging; Calls: Int;
begin
  Logger := TLegacyLogger.Create('child');
  Calls := 0;
  Scope := Logger.At(llDebug);
  Scope.Log(function(): string begin Inc(Calls); Result := 'hidden'; end);
  AssertEquals('legacy disabled checked once', 1, Logger.Checks);
  AssertEquals('legacy supplier skipped', 0, Calls);
  Scope := Logger.At(llInfo);
  AssertEquals('legacy enabled checked once', 2, Logger.Checks);
  AssertEquals('legacy handle creation is silent', 0, Logger.Emissions);
  Scope.Log('child message');
  Scope := nil;
  AssertEquals('legacy no leave', 1, Logger.Emissions);
end;

initialization
  RegisterTest(TSlogAdmissionTests);
end.
