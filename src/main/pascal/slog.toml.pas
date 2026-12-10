(* Reads version 1 logging TOML into a configuration collector. Checks table
   keys, types and option values and identifies the failing file and field. *)
unit Slog.Toml;

interface

uses Slog.Contracts;

procedure LoadSlogToml(const FileName: string; const Collector: TSlogConfig);

implementation

uses Classes, SysUtils, Toml.Reader, Toml.Types, Slog.Api, Slog.Model;

procedure Bad(const Path, Message: string);
begin
  raise ESlogConfig.Create(Path + ': ' + Message);
end;

function RequireTable(Value: TTOMLData; const Path: string): TTOMLTable;
begin
  if (Value = nil) or not Value.IsTable() then Bad(Path, 'expected table');
  Result := TTOMLTable(Value);
end;

function StringField(Table: TTOMLTable; const Key, Path: string): string;
var Value: TTOMLData;
begin
  Value := Table.Find(Key);
  if (Value = nil) or not Value.IsString() then Bad(Path + '.' + Key, 'expected string');
  Result := Value.AsString;
end;

function IntegerField(Table: TTOMLTable; const Key, Path: string): Int64;
var Value: TTOMLData;
begin
  Value := Table.Find(Key);
  if (Value = nil) or not Value.IsInteger() then Bad(Path + '.' + Key, 'expected integer');
  Result := Value.AsInt64;
end;

function Narrow(Value: Int64; const Path: string): Int;
begin
  if (Value < Low(Int)) or (Value > High(Int)) then Bad(Path, 'integer out of range');
  Result := Int(Value);
end;

function StringArray(Table: TTOMLTable; const Key, Path: string): TSlogStrings;
var Value: TTOMLData; Arr: TTOMLArray; I: Int;
begin
  Value := Table.Find(Key);
  if (Value = nil) or not Value.IsArray() then Bad(Path + '.' + Key, 'expected array');
  Arr := TTOMLArray(Value);
  SetLength(Result, Arr.Count);
  for I := 0 to Arr.Count - 1 do
  begin
    Value := Arr[I];
    if not Value.IsString() then Bad(Path + '.' + Key, 'expected array of strings');
    Result[I] := Value.AsString;
  end;
end;

procedure Keys(Table: TTOMLTable; const Allowed: array of string; const Path: string);
var I, J: Int; Found: Boolean;
begin
  for I := 0 to Table.Count - 1 do
  begin
    Found := False;
    for J := 0 to High(Allowed) do
      if Table.Names[I] = Allowed[J] then Found := True;
    if not Found then Bad(Path + '.' + Table.Names[I], 'unknown key');
  end;
end;

procedure Scope(Table: TTOMLTable; const Name, Path: string; const Collector: TSlogConfig);
var S: string; Level: TLogLevel; Names: TSlogStrings;
begin
  Keys(Table, ['minimum', 'emitters'], Path);
  if Table.Contains('minimum') then
  begin
    S := StringField(Table, 'minimum', Path);
    if S = 'trace' then Level := llTrace
    else if S = 'debug' then Level := llDebug
    else if S = 'info' then Level := llInfo
    else if S = 'warn' then Level := llWarn
    else if S = 'error' then Level := llError
    else begin Bad(Path + '.minimum', 'unknown level ' + S); Level := llInfo; end;
    Collector.SetMinimum(Name, Level);
  end;
  if Table.Contains('emitters') then
  begin
    Names := StringArray(Table, 'emitters', Path);
    Collector.SetEmitters(Name, Names);
  end;
end;

procedure Definition(Table: TTOMLTable; const Section, Name, Path: string; const Collector: TSlogConfig);
var Kind, S, A, B: string; N, M: Int64; Names: TSlogStrings; Stream: TConsoleStream; Overflow: TQueueOverflow;
begin
  Kind := StringField(Table, 'type', Path);
  if (Section = 'layouts') and (Kind = 'text') then
  begin
    Keys(Table, ['type', 'pattern'], Path);
    Collector.TextLayout(Name, StringField(Table, 'pattern', Path));
  end
  else if (Section = 'layouts') and (Kind = 'json_lines') then
  begin
    Keys(Table, ['type', 'context_keys'], Path);
    Names := StringArray(Table, 'context_keys', Path);
    Collector.JsonLinesLayout(Name, Names);
  end
  else if (Section = 'sinks') and (Kind = 'console') then
  begin
    Keys(Table, ['type', 'stream'], Path);
    S := StringField(Table, 'stream', Path);
    if S = 'stdout' then Stream := csStdOut
    else if S = 'stderr' then Stream := csStdErr
    else begin Bad(Path + '.stream', 'unknown stream ' + S); Stream := csStdOut; end;
    Collector.ConsoleSink(Name, Stream);
  end
  else if (Section = 'sinks') and (Kind = 'rolling_file') then
  begin
    Keys(Table, ['type', 'path', 'max_bytes', 'backups'], Path);
    S := StringField(Table, 'path', Path);
    N := IntegerField(Table, 'max_bytes', Path);
    M := IntegerField(Table, 'backups', Path);
    Collector.RollingFileSink(Name, S, N, Narrow(M, Path + '.backups'));
  end
  else if (Section = 'emitters') and (Kind = 'writer') then
  begin
    Keys(Table, ['type', 'layout', 'sink'], Path);
    A := StringField(Table, 'layout', Path);
    B := StringField(Table, 'sink', Path);
    Collector.Writer(Name, A, B);
  end
  else if (Section = 'emitters') and (Kind = 'async') then
  begin
    Keys(Table, ['type', 'inner', 'capacity', 'overflow'], Path);
    A := StringField(Table, 'inner', Path);
    N := IntegerField(Table, 'capacity', Path);
    S := StringField(Table, 'overflow', Path);
    if S = 'block' then Overflow := qoBlock
    else if S = 'drop_newest' then Overflow := qoDropNewest
    else begin Bad(Path + '.overflow', 'unknown overflow ' + S); Overflow := qoBlock; end;
    Collector.Async(Name, A, Narrow(N, Path + '.capacity'), Overflow);
  end
  else Bad(Path + '.type', 'unknown ' + Section + ' type ' + Kind);
end;

procedure LoadSlogToml(const FileName: string; const Collector: TSlogConfig);
var Lines: TStringList; Root, Section, Item: TTOMLTable; I, J: Int; Name, Path: string; V: TTOMLData;
begin
  try
    Lines := TStringList.Create();
    Lines.LoadFromFile(FileName);
    Root := GetTOML(Lines.Text);
    Keys(Root, ['version', 'root', 'scopes', 'layouts', 'sinks', 'emitters'], '');
    V := Root.Find('version');
    if (V = nil) or not V.IsInteger() then Bad('version', 'expected integer version 1');
    if V.AsInt64 <> 1 then Bad('version', 'unsupported version');
    for I := 0 to Root.Count - 1 do
    begin
      Name := Root.Names[I];
      if Name = 'version' then Continue;
      Section := RequireTable(Root.ItemsByIndex[I], Name);
      if Name = 'root' then Scope(Section, '', 'root', Collector)
      else
        for J := 0 to Section.Count - 1 do
        begin
          Path := Name + '.' + Section.Names[J];
          Item := RequireTable(Section.ItemsByIndex[J], Path);
          if Name = 'scopes' then Scope(Item, Section.Names[J], Path, Collector)
          else Definition(Item, Name, Section.Names[J], Path, Collector);
        end;
    end;
  except
    on E: Exception do raise ESlogConfig.Create(FileName + ': ' + E.Message);
  end;
end;

end.
