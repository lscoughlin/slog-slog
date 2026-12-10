(* Checks rotation across restarts, injected file failures and concurrent writes. *)
unit Slog.Rolling.Tests;
interface
uses Blaise.Testing, SysUtils, Classes, Streams, Slog.Rolling;
type
  TSlogRollingTests = class(TTestCase)
  published
    procedure TestRotationAndRestart;
    procedure TestFailures;
    procedure TestConcurrentLines;
  end;
implementation
uses IO.Files;
type
  TWriter = class(TThread)
  public
    Sink: TRollingFileSink;
    Value: string;
    procedure Execute; override;
  end;
  TFailOps = class(TRollingFileOperations)
  public
    FailRename, FailReopen, FailWrite: Boolean;
    Opens: Int;
    procedure Open(const Path: string; out Stream: TFileOutputStream); override;
    function Rename(const Source, Destination: string): Boolean; override;
    function Write(Stream: TFileOutputStream; const Data: string): Int; override;
  end;
procedure TWriter.Execute;
var I: Int;
begin
  for I := 1 to 100 do Sink.WriteLine(Value);
end;
procedure TFailOps.Open(const Path: string; out Stream: TFileOutputStream);
begin
  Opens := Opens + 1;
  if FailReopen and (Opens > 1) then raise Exception.Create('injected reopen');
  inherited Open(Path, Stream);
end;
function TFailOps.Rename(const Source, Destination: string): Boolean;
begin
  if FailRename then Exit(False);
  Result := inherited Rename(Source, Destination);
end;
function TFailOps.Write(Stream: TFileOutputStream; const Data: string): Int;
begin
  if FailWrite then Exit(0);
  Result := inherited Write(Stream, Data);
end;
function Root(): string;
var P: string;
begin
  P := GetTempFileName(GetTempDir(), 'slog');
  DeleteFile(P);
  if not ForceDirectories(P) then raise Exception.Create('temp directory: ' + P);
  Result := P;
end;
procedure TSlogRollingTests.TestRotationAndRestart;
var D, P: string; S: TRollingFileSink;
begin
  D := Root(); P := D + '/nested/log';
  S := TRollingFileSink.Create(P, 6, 2);
  S.WriteLine('é'); S.WriteLine('ab'); S.WriteLine('1234567'); S.WriteLine('x'); S.Close();
  AssertEquals('first archive bytes', 'é' + #10 + 'ab' + #10, ReadFile(P + '.000001'));
  AssertEquals('oversized archive', '1234567' + #10, ReadFile(P + '.000002'));
  AssertEquals('active', 'x' + #10, ReadFile(P));
  WriteFile(P + '.unrelated', 'keep');
  S := TRollingFileSink.Create(P, 6, 2);
  S.WriteLine('1234'); S.Close();
  AssertTrue('oldest pruned', not FileExists(P + '.000001'));
  AssertEquals('restart archive', 'x' + #10, ReadFile(P + '.000003'));
  AssertEquals('unrelated preserved', 'keep', ReadFile(P + '.unrelated'));
end;
procedure TSlogRollingTests.TestFailures;
var D, P, Msg: string; S: TRollingFileSink; O: TFailOps; I: Int;
begin
  for I := 0 to 2 do
  begin
    D := Root(); P := D + '/log'; O := TFailOps.Create();
    S := TRollingFileSink.Create(P, 2, 1, O);
    S.WriteLine('a');
    O.FailRename := I = 0; O.FailReopen := I = 1; O.FailWrite := I = 2;
    Msg := '';
    try S.WriteLine('b'); except on E: Exception do Msg := E.Message; end;
    AssertTrue('failure names path', Pos(P, Msg) > 0);
    Msg := '';
    try S.WriteLine('c'); except on E: Exception do Msg := E.Message; end;
    AssertTrue('sink remains faulted', Pos(P, Msg) > 0);
    if I = 0 then AssertEquals('rename preserves active', 'a' + #10, ReadFile(P));
    if I = 1 then AssertEquals('reopen preserves archive', 'a' + #10, ReadFile(P + '.000001'));
    try S.Close(); except on E: Exception do begin end; end;
  end;
end;
procedure TSlogRollingTests.TestConcurrentLines;
var D, P, Data: string; S: TRollingFileSink; A, B: TWriter; I, ACount, BCount: Int;
begin
  D := Root(); P := D + '/log';
  S := TRollingFileSink.Create(P, 100000, 2);
  A := TWriter.Create(True); B := TWriter.Create(True);
  A.Sink := S; B.Sink := S; A.Value := 'aaaa'; B.Value := 'bbbb';
  A.Start(); B.Start(); A.WaitFor(); B.WaitFor(); S.Close();
  Data := ReadFile(P);
  AssertEquals('all complete bytes', 1000, Length(Data));
  ACount := 0; BCount := 0;
  for I := 0 to 199 do
  begin
    if Copy(Data, I * 5, 5) = 'aaaa' + #10 then ACount := ACount + 1
    else if Copy(Data, I * 5, 5) = 'bbbb' + #10 then BCount := BCount + 1;
  end;
  AssertEquals('first writer lines', 100, ACount);
  AssertEquals('second writer lines', 100, BCount);
end;
initialization
  RegisterTest(TSlogRollingTests);
end.
