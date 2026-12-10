(* Formats an event as a single text line or JSON object. Text layouts compile
   their patterns up front and JSON layouts select named context keys. *)
unit Slog.Layouts;

interface

uses Slog.Api, Slog.Contracts;

type
  TLayoutPart = record
    Kind: Int;
    Value: string;
  end;
  TTextLogLayout = class(TLogLayout)
  private
    FParts: array of TLayoutPart;
  public
    constructor Create(const Pattern: string);
    function Render(const Entry: TLogRecord): string; override;
  end;
  TJsonLinesLogLayout = class(TLogLayout)
  private
    FKeys: array of string;
  public
    constructor Create(const ContextKeys: array of string);
    function Render(const Entry: TLogRecord): string; override;
  end;

procedure ValidateTextPattern(const Pattern: string);

implementation

uses SysUtils, StrUtils, JSON.Writer;

const
  Levels: array[TLogLevel] of string = ('TRACE', 'DEBUG', 'INFO', 'WARN', 'ERROR');
  JsonLevels: array[TLogLevel] of string = ('trace', 'debug', 'info', 'warn', 'error');
  Kinds: array[TLogKind] of string = ('message', 'enter', 'leave');

constructor TTextLogLayout.Create(const Pattern: string);
var
  I, Start, N, Kind: Int;
  Literal, Token: string;
  procedure AddPart(K: Int; const V: string);
  var Index: Int;
  begin
    Index := Length(FParts);
    SetLength(FParts, Index + 1);
    FParts[Index].Kind := K;
    FParts[Index].Value := V;
  end;
begin
  I := 0;
  Literal := '';
  N := Length(Pattern);
  while I < N do
  begin
    if (Pattern[I] = #10) or (Pattern[I] = #13) then
      raise ESlogConfig.Create('Text pattern contains a line break');
    if Pattern[I] = '{' then
    begin
      if (I + 1 < N) and (Pattern[I + 1] = '{') then
      begin
        Literal := Literal + '{';
        I := I + 2;
      end
      else
      begin
        if Literal <> '' then AddPart(0, Literal);
        Literal := '';
        I := I + 1;
        Start := I;
        while (I < N) and (Pattern[I] <> '}') do
        begin
          if (Pattern[I] = '{') or (Pattern[I] = #10) or (Pattern[I] = #13) then
            raise ESlogConfig.Create('Malformed text pattern');
          I := I + 1;
        end;
        if I >= N then raise ESlogConfig.Create('Unclosed text pattern token');
        Token := Copy(Pattern, Start, I - Start);
        Kind := 0;
        if Token = 'timestamp' then Kind := 1
        else if Token = 'level' then Kind := 2
        else if Token = 'kind' then Kind := 3
        else if Token = 'scope' then Kind := 4
        else if Token = 'text' then Kind := 5
        else if Token = 'exception' then Kind := 6
        else if (Length(Token) > 8) and (Copy(Token, 0, 8) = 'context.') then
        begin
          Kind := 7;
          Token := Copy(Token, 8, Length(Token) - 8);
        end;
        if Kind = 0 then raise ESlogConfig.Create('Unknown text pattern token: ' + Token);
        AddPart(Kind, Token);
        I := I + 1;
      end;
    end
    else if Pattern[I] = '}' then
    begin
      if (I + 1 >= N) or (Pattern[I + 1] <> '}') then
        raise ESlogConfig.Create('Unmatched closing brace in text pattern');
      Literal := Literal + '}';
      I := I + 2;
    end
    else
    begin
      Literal := Literal + Copy(Pattern, I, 1);
      I := I + 1;
    end;
  end;
  if Literal <> '' then AddPart(0, Literal);
end;

procedure ValidateTextPattern(const Pattern: string);
var Layout: TTextLogLayout;
begin
  Layout := TTextLogLayout.Create(Pattern);
end;

function EscapeLine(const Value: string): string;
begin
  Result := ReplaceAll(ReplaceAll(Value, #13, '\r'), #10, '\n');
end;

function TTextLogLayout.Render(const Entry: TLogRecord): string;
var I: Int; Value: string;
begin
  Result := '';
  for I := 0 to Length(FParts) - 1 do
  begin
    Value := '';
    case FParts[I].Kind of
      0: Value := FParts[I].Value;
      1: Value := Entry.Timestamp.ToString();
      2: Value := Levels[Entry.Level];
      3: Value := Kinds[Entry.Kind];
      4: Value := Entry.ScopeName;
      5: Value := Entry.Text;
      6: if Entry.Exception <> nil then
           Value := Entry.Exception.ClassName + ': ' + Entry.Exception.Message;
      7: if Entry.Context <> nil then
           Entry.Context.TryGetValue(FParts[I].Value, Value);
    end;
    Result := Result + EscapeLine(Value);
  end;
end;

constructor TJsonLinesLogLayout.Create(const ContextKeys: array of string);
var I: Int;
begin
  SetLength(FKeys, Length(ContextKeys));
  for I := 0 to Length(ContextKeys) - 1 do FKeys[I] := ContextKeys[I];
end;

function TJsonLinesLogLayout.Render(const Entry: TLogRecord): string;
var Writer: TJSONWriter; I: Int; Value: string;
begin
  Writer := TJSONWriter.Create();
  Writer.BeginObject();
  Writer.WriteString('timestamp', Entry.Timestamp.ToString());
  Writer.WriteString('level', JsonLevels[Entry.Level]);
  Writer.WriteString('kind', Kinds[Entry.Kind]);
  Writer.WriteString('scope', Entry.ScopeName);
  Writer.WriteString('text', Entry.Text);
  if Entry.Exception <> nil then
  begin
    Writer.WriteKey('exception');
    Writer.BeginObject();
    Writer.WriteString('class', Entry.Exception.ClassName);
    Writer.WriteString('message', Entry.Exception.Message);
    Writer.EndObject();
  end;
  Writer.WriteKey('context');
  Writer.BeginObject();
  if Entry.Context <> nil then
    for I := 0 to Length(FKeys) - 1 do
      if Entry.Context.TryGetValue(FKeys[I], Value) then
        Writer.WriteString(FKeys[I], Value);
  Writer.EndObject();
  Writer.EndObject();
  Result := Writer.ToString();
end;

end.
