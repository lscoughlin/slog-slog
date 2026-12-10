(* Serializes complete lines to standard output or standard error. Closing a
   sink leaves the process standard streams available to the application. *)
unit Slog.Console;
interface
uses Classes, Streams, Slog.Contracts;
type
  TConsoleSerialization = class
  private
    FLock: TCriticalSection;
  public
    constructor Create();
  end;
  TConsoleLogSink = class(TLogSink)
  private
    FSerialization: TConsoleSerialization;
    FStream: TFileOutputStream;
    FClosed: Boolean;
  public
    constructor Create(Stream: TConsoleStream; Serialization: TConsoleSerialization);
    procedure WriteLine(const Line: string); override;
    procedure Flush(); override;
    procedure Close(); override;
  end;
implementation
constructor TConsoleSerialization.Create();
begin
  FLock := TCriticalSection.Create();
end;
constructor TConsoleLogSink.Create(Stream: TConsoleStream; Serialization: TConsoleSerialization);
begin
  FSerialization := Serialization;
  { The Blaise descriptor layer maps 1 and 2 to the OS standard streams. }
  if Stream = csStdOut then
    FStream := TFileOutputStream.FromHandle(1)
  else
    FStream := TFileOutputStream.FromHandle(2);
end;
procedure TConsoleLogSink.WriteLine(const Line: string);
var Data: string;
begin
  FSerialization.FLock.Enter();
  try
    if FClosed then raise ESlogOutput.Create('Console sink is closed');
    Data := Line + #10;
    FStream.Write(Pointer(Data), Length(Data));
  finally
    FSerialization.FLock.Leave();
  end;
end;
procedure TConsoleLogSink.Flush();
begin
  { Blaise standard output writes go directly to the OS. }
end;
procedure TConsoleLogSink.Close();
begin
  FSerialization.FLock.Enter();
  try
    if not FClosed then
    begin
      FStream.Close();
      FClosed := True;
    end;
  finally
    FSerialization.FLock.Leave();
  end;
end;
end.
