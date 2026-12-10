(* Checks text and JSON rendering against captured records and invalid patterns. *)
unit Slog.Layouts.Tests;
interface
uses Blaise.Testing;
type
  TSlogLayoutsTests = class(TTestCase)
  published
    procedure TestRenderAndSnapshot;
    procedure TestInvalidPatterns;
  end;
implementation
uses Slog.Api, Slog.Context, Slog.Contracts, Slog.Layouts, SysUtils, Json.Parser, Json.Types;
procedure TSlogLayoutsTests.TestRenderAndSnapshot;
var E: TLogRecord; C: TLogContext; T: TTextLogLayout; J: TJsonLinesLogLayout;
    Obj, Context, Ex: TJSONObject; Parser: TJSONParser; Line: string;
begin
  C := NewLogContext();
  C['empty'] := '';
  C['id'] := 'hé' + #10 + '"';
  E.Context := CaptureLogContext();
  E.Exception := Exception.Create('bad' + #13 + 'value');
  E.Timestamp.Nanoseconds := 0;
  E.Level := llInfo;
  E.Kind := lkEnter;
  E.ScopeName := 'unit';
  E.Text := 'hello' + #10 + 'world';
  C := nil;
  T := TTextLogLayout.Create('{{{level}}} {timestamp} {kind} {scope} {text} {context.id} {context.missing} {exception}');
  Line := T.Render(E);
  AssertEquals('text layout', '{INFO} 1970-01-01T00:00:00Z enter unit hello\nworld hé\n"  Exception: bad\rvalue', Line);
  J := TJsonLinesLogLayout.Create(['empty', 'id', 'missing']);
  Parser := TJSONParser.Create(J.Render(E));
  Obj := TJSONObject(Parser.Parse());
  AssertEquals('timestamp', '1970-01-01T00:00:00Z', Obj.Strings['timestamp']);
  AssertEquals('level', 'info', Obj.Strings['level']);
  AssertEquals('kind', 'enter', Obj.Strings['kind']);
  AssertEquals('text', E.Text, Obj.Strings['text']);
  Context := Obj.Objects['context'];
  AssertEquals('empty retained', '', Context.Strings['empty']);
  AssertEquals('utf8 retained', 'hé' + #10 + '"', Context.Strings['id']);
  AssertTrue('missing omitted', not Context.Contains('missing'));
  Ex := Obj.Objects['exception'];
  AssertEquals('class', 'Exception', Ex.Strings['class']);
  AssertEquals('message', 'bad' + #13 + 'value', Ex.Strings['message']);
end;
procedure TSlogLayoutsTests.TestInvalidPatterns;
var Failed: Boolean;
begin
  Failed := False;
  try ValidateTextPattern('{unknown}'); except on E: ESlogConfig do Failed := True; end;
  AssertTrue('unknown', Failed);
  Failed := False;
  try ValidateTextPattern('{text'); except on E: ESlogConfig do Failed := True; end;
  AssertTrue('unclosed', Failed);
  Failed := False;
  try ValidateTextPattern('a' + #10 + 'b'); except on E: ESlogConfig do Failed := True; end;
  AssertTrue('newline', Failed);
end;
initialization
  RegisterTest(TSlogLayoutsTests);
end.
