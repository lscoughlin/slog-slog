(* Renders each record through a layout and sends the resulting line to its sink. *)
unit Slog.Writer;
interface
uses Slog.Api, Slog.Contracts;
type
  TWriterLogEmitter = class(TLogEmitter)
  private
    FLayout: TLogLayout;
    FSink: TLogSink;
  public
    constructor Create(Layout: TLogLayout; Sink: TLogSink);
    procedure Emit(const Entry: TLogRecord); override;
  end;
implementation
constructor TWriterLogEmitter.Create(Layout: TLogLayout; Sink: TLogSink);
begin
  FLayout := Layout;
  FSink := Sink;
end;
procedure TWriterLogEmitter.Emit(const Entry: TLogRecord);
var Line: string;
begin
  Line := FLayout.Render(Entry);
  FSink.WriteLine(Line);
end;
end.
