(* Shared test doubles for exercising the logging backend in memory. *)
unit Slog.Test.Support;

interface

uses Classes, Slog.Api, Slog.Contracts;

type
  TRecordingEmitter = class(TLogEmitter)
  public
    Calls: Int;
    Last: TLogRecord;
    procedure Emit(const Entry: TLogRecord); override;
  end;

  TRecordingSink = class(TLogSink)
  public
    Calls: string;
    procedure WriteLine(const Line: string); override;
    procedure Flush(); override;
    procedure Close(); override;
  end;

  TGateEmitter = class(TRecordingEmitter)
  public
    Entered, Proceed: TEvent;
    Fail: Boolean;
    constructor Create();
    procedure Emit(const Entry: TLogRecord); override;
  end;

implementation

procedure TRecordingEmitter.Emit(const Entry: TLogRecord);
begin
  Inc(Calls);
  Last := Entry;
end;

procedure TRecordingSink.WriteLine(const Line: string);
begin
  Calls := Calls + 'write:' + Line + ';';
end;

procedure TRecordingSink.Flush();
begin
  Calls := Calls + 'flush;';
end;

procedure TRecordingSink.Close();
begin
  Calls := Calls + 'close;';
end;

constructor TGateEmitter.Create();
begin
  Entered := TEvent.Create(True, False);
  Proceed := TEvent.Create(True, False);
end;

procedure TGateEmitter.Emit(const Entry: TLogRecord);
begin
  Entered.SetEvent();
  if Proceed.WaitFor(5000) <> wrSignaled then
    raise ESlogOutput.Create('Test emitter gate timed out');
  if Fail then raise ESlogOutput.Create('Test emitter fault');
  inherited Emit(Entry);
end;

end.
