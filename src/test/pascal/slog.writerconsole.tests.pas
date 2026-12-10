(* Checks writer output and verifies that closing a console sink preserves the streams. *)
unit Slog.WriterConsole.Tests;
interface
uses Blaise.Testing;
type
  TSlogWriterConsoleTests = class(TTestCase)
  published
    procedure TestWriter;
    procedure TestConsoleClose;
  end;
implementation
uses Slog.Api, Slog.Contracts, Slog.Writer, Slog.Console, SysUtils;
type
  TTestLayout = class(TLogLayout)
    Calls: Int;
    Fail: Boolean;
    function Render(const Entry: TLogRecord): string; override;
  end;
  TTestSink = class(TLogSink)
    Calls: Int;
    Line: string;
    procedure WriteLine(const S: string); override;
    procedure Flush(); override;
    procedure Close(); override;
  end;
function TTestLayout.Render(const Entry: TLogRecord): string;
begin
  Inc(Calls);
  if Fail then raise Exception.Create('render failure');
  Result := Entry.Text;
end;
procedure TTestSink.WriteLine(const S: string);
begin Inc(Calls); Line := S; end;
procedure TTestSink.Flush(); begin end;
procedure TTestSink.Close(); begin end;
procedure TSlogWriterConsoleTests.TestWriter;
var L: TTestLayout; S: TTestSink; W: TWriterLogEmitter; E: TLogRecord; Failed: Boolean;
begin
  L := TTestLayout.Create(); S := TTestSink.Create();
  W := TWriterLogEmitter.Create(L, S); E.Text := 'line';
  W.Emit(E);
  AssertEquals('one render', 1, L.Calls);
  AssertEquals('one write', 1, S.Calls);
  AssertEquals('line', 'line', S.Line);
  L.Fail := True; Failed := False;
  try W.Emit(E); except on X: Exception do Failed := True; end;
  AssertTrue('exception propagated', Failed);
  AssertEquals('no partial write', 1, S.Calls);
end;
procedure TSlogWriterConsoleTests.TestConsoleClose;
var Lock: TConsoleSerialization; A, B: TConsoleLogSink; Failed: Boolean;
begin
  Lock := TConsoleSerialization.Create();
  A := TConsoleLogSink.Create(csStdErr, Lock);
  B := TConsoleLogSink.Create(csStdErr, Lock);
  A.Close(); A.Close(); B.Flush();
  Failed := False;
  try A.WriteLine('closed'); except on E: ESlogOutput do Failed := True; end;
  AssertTrue('closed fails', Failed);
  B.Close();
end;
initialization
  RegisterTest(TSlogWriterConsoleTests);
end.
