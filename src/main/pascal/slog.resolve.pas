(* Merges code and file definitions, validates references and cycles, and
   resolves inherited scope routes and the resources needed to activate them. *)
unit Slog.Resolve;
interface
uses Slog.Model;
function ResolveSlog(const CodeLayers: TSlogLayers; const FileLayer: TSlogLayer;
  const BaseDirectory: string): TResolvedConfig;
implementation
uses SysUtils, Generics.Collections, Slog.Contracts;
type
  TResolved = class(TResolvedConfig)
  private
    States: array of Int;
    Routes: array of TRoute;
    ScopeIds: TDictionary<string, Int>;
    Stack: TSlogIndices;
    MinimumOrigins, EmitterOrigins: TSlogStrings;
    function LayoutIndex(const Name: string): Int;
    function SinkIndex(const Name: string): Int;
    function EmitterIndex(const Name: string): Int;
    function ScopeIndex(const Name: string): Int;
    procedure Merge(Layer: TSlogLayer; Overlay: Boolean);
    procedure Validate(const BaseDirectory: string);
    procedure BuildRoutes();
    procedure ResolveRoute(const ScopeName: string; out Route: TRoute);
    procedure Visit(Id: Int; Reachable: Boolean);
  public
    constructor Create();
    procedure Lookup(const ScopeName: string; out Route: TRoute); override;
  end;
procedure AddIndex(var A: TSlogIndices; N: Int);
var I: Int;
begin
  for I := 0 to Length(A) - 1 do if A[I] = N then Exit;
  SetLength(A, Length(A) + 1); A[Length(A) - 1] := N;
end;
function CopyStrings(const A: TSlogStrings): TSlogStrings;
var I: Int;
begin
  SetLength(Result, Length(A));
  for I := 0 to Length(A) - 1 do Result[I] := A[I];
end;
constructor TResolved.Create();
begin
  Definitions := TSlogLayer.Create();
end;
function TResolved.LayoutIndex(const Name: string): Int;
var I: Int;
begin
  for I := 0 to Length(Definitions.Layouts) - 1 do
    if Definitions.Layouts[I].Name = Name then Exit(I);
  Result := -1;
end;
function TResolved.SinkIndex(const Name: string): Int;
var I: Int;
begin
  for I := 0 to Length(Definitions.Sinks) - 1 do
    if Definitions.Sinks[I].Name = Name then Exit(I);
  Result := -1;
end;
function TResolved.EmitterIndex(const Name: string): Int;
var I: Int;
begin
  for I := 0 to Length(Definitions.Emitters) - 1 do
    if Definitions.Emitters[I].Name = Name then Exit(I);
  Result := -1;
end;
function TResolved.ScopeIndex(const Name: string): Int;
var I: Int;
begin
  for I := 0 to Length(Definitions.Scopes) - 1 do
    if Definitions.Scopes[I].Name = Name then Exit(I);
  Result := -1;
end;
procedure TResolved.Merge(Layer: TSlogLayer; Overlay: Boolean);
var I, J: Int; L: TLayoutSpec; S: TSinkSpec; E: TEmitterSpec; C, Old: TScopeSpec;
begin
  if Layer = nil then Exit;
  for I := 0 to Length(Layer.Layouts) - 1 do
  begin
    L := Layer.Layouts[I]; J := LayoutIndex(L.Name);
    if (J >= 0) and not Overlay then
      raise ESlogConfig.Create('duplicate layout ' + L.Name + ': ' + Definitions.Layouts[J].Origin + ', ' + L.Origin);
    if J < 0 then begin J := Length(Definitions.Layouts); SetLength(Definitions.Layouts, J + 1); end;
    L.ContextKeys := CopyStrings(L.ContextKeys); Definitions.Layouts[J] := L;
  end;
  for I := 0 to Length(Layer.Sinks) - 1 do
  begin
    S := Layer.Sinks[I]; J := SinkIndex(S.Name);
    if (J >= 0) and not Overlay then
      raise ESlogConfig.Create('duplicate sink ' + S.Name + ': ' + Definitions.Sinks[J].Origin + ', ' + S.Origin);
    if J < 0 then begin J := Length(Definitions.Sinks); SetLength(Definitions.Sinks, J + 1); end;
    Definitions.Sinks[J] := S;
  end;
  for I := 0 to Length(Layer.Emitters) - 1 do
  begin
    E := Layer.Emitters[I]; J := EmitterIndex(E.Name);
    if (J >= 0) and not Overlay then
      raise ESlogConfig.Create('duplicate emitter ' + E.Name + ': ' + Definitions.Emitters[J].Origin + ', ' + E.Origin);
    if J < 0 then begin J := Length(Definitions.Emitters); SetLength(Definitions.Emitters, J + 1); end;
    Definitions.Emitters[J] := E;
  end;
  for I := 0 to Length(Layer.Scopes) - 1 do
  begin
    C := Layer.Scopes[I]; J := ScopeIndex(C.Name);
    if J < 0 then
    begin
      J := Length(Definitions.Scopes); SetLength(Definitions.Scopes, J + 1);
      SetLength(MinimumOrigins, J + 1); SetLength(EmitterOrigins, J + 1);
      Old.Name := C.Name; Old.Origin := C.Origin; Old.HasMinimum := False; Old.HasEmitters := False;
    end
    else Old := Definitions.Scopes[J];
    if C.HasMinimum then
    begin
      if Old.HasMinimum and not Overlay then
        raise ESlogConfig.Create('duplicate scope minimum ' + C.Name + ': ' + MinimumOrigins[J] + ', ' + C.Origin);
      Old.HasMinimum := True; Old.Minimum := C.Minimum; MinimumOrigins[J] := C.Origin;
    end;
    if C.HasEmitters then
    begin
      if Old.HasEmitters and not Overlay then
        raise ESlogConfig.Create('duplicate scope emitters ' + C.Name + ': ' + EmitterOrigins[J] + ', ' + C.Origin);
      Old.HasEmitters := True; Old.EmitterNames := CopyStrings(C.EmitterNames); EmitterOrigins[J] := C.Origin;
    end;
    Definitions.Scopes[J] := Old;
  end;
end;
procedure TResolved.Visit(Id: Int; Reachable: Boolean);
var E: TEmitterSpec; I, Start: Int; Chain: string;
begin
  if States[Id] = 2 then Exit;
  if States[Id] = 1 then
  begin
    Start := 0;
    while (Start < Length(Stack)) and (Stack[Start] <> Id) do Start := Start + 1;
    Chain := '';
    for I := Start to Length(Stack) - 1 do Chain := Chain + Definitions.Emitters[Stack[I]].Name + ' -> ';
    raise ESlogConfig.Create('emitter cycle ' + Chain + Definitions.Emitters[Id].Name + ': ' + Definitions.Emitters[Id].Origin);
  end;
  States[Id] := 1; SetLength(Stack, Length(Stack) + 1); Stack[Length(Stack) - 1] := Id;
  E := Definitions.Emitters[Id];
  if E.Kind = emitterAsync then Visit(E.InnerId, Reachable)
  else if Reachable then
  begin
    AddIndex(LayoutOrder, E.LayoutId); AddIndex(SinkOrder, E.SinkId);
  end;
  SetLength(Stack, Length(Stack) - 1); States[Id] := 2;
  if Reachable then AddIndex(EmitterOrder, Id);
end;
procedure TResolved.Validate(const BaseDirectory: string);
var I, J, K, Id: Int; E: TEmitterSpec; S: TSinkSpec; C: TScopeSpec; P, B: string;
begin
  for I := 0 to Length(Definitions.Layouts) - 1 do
    if Definitions.Layouts[I].Name = '' then raise ESlogConfig.Create('empty layout name: ' + Definitions.Layouts[I].Origin);
  B := ExpandFileName(BaseDirectory);
  for I := 0 to Length(Definitions.Sinks) - 1 do
  begin
    S := Definitions.Sinks[I];
    if S.Name = '' then raise ESlogConfig.Create('empty sink name: ' + S.Origin);
    if S.Kind = sinkRollingFile then
    begin
      if (S.Path = '') or (S.MaxBytes <= 0) or (S.Backups < 1) then
        raise ESlogConfig.Create('invalid rolling sink ' + S.Name + ': ' + S.Origin);
      P := S.Path;
      if (Copy(P, 0, 1) <> '/') and (Copy(P, 0, 1) <> DirectorySeparator) and (ExtractFileDrive(P) = '') then
        P := B + DirectorySeparator + P;
      S.Path := ExpandFileName(P); Definitions.Sinks[I] := S;
    end;
  end;
  for I := 0 to Length(Definitions.Emitters) - 1 do
  begin
    E := Definitions.Emitters[I]; E.LayoutId := -1; E.SinkId := -1; E.InnerId := -1;
    if E.Name = '' then raise ESlogConfig.Create('empty emitter name: ' + E.Origin);
    if E.Kind = emitterWriter then
    begin
      E.LayoutId := LayoutIndex(E.LayoutName); E.SinkId := SinkIndex(E.SinkName);
      if E.LayoutId < 0 then raise ESlogConfig.Create('unknown layout ' + E.LayoutName + ' in ' + E.Name + ': ' + E.Origin);
      if E.SinkId < 0 then raise ESlogConfig.Create('unknown sink ' + E.SinkName + ' in ' + E.Name + ': ' + E.Origin);
    end
    else
    begin
      E.InnerId := EmitterIndex(E.InnerName);
      if E.InnerId < 0 then raise ESlogConfig.Create('unknown emitter ' + E.InnerName + ' in ' + E.Name + ': ' + E.Origin);
      if E.Capacity <= 0 then raise ESlogConfig.Create('invalid capacity in ' + E.Name + ': ' + E.Origin);
    end;
    Definitions.Emitters[I] := E;
  end;
  Id := ScopeIndex('');
  if (Id < 0) then raise ESlogConfig.Create('root scope is missing');
  if not Definitions.Scopes[Id].HasMinimum or not Definitions.Scopes[Id].HasEmitters then
    raise ESlogConfig.Create('root scope requires minimum and emitters: ' + Definitions.Scopes[Id].Origin);
  for I := 0 to Length(Definitions.Scopes) - 1 do
  begin
    C := Definitions.Scopes[I];
    if C.HasEmitters then
      for J := 0 to Length(C.EmitterNames) - 1 do
      begin
        if EmitterIndex(C.EmitterNames[J]) < 0 then
          raise ESlogConfig.Create('unknown emitter ' + C.EmitterNames[J] + ' in scope ' + C.Name + ': ' + EmitterOrigins[I]);
        for K := 0 to J - 1 do if C.EmitterNames[K] = C.EmitterNames[J] then
          raise ESlogConfig.Create('duplicate emitter ' + C.EmitterNames[J] + ' in scope ' + C.Name + ': ' + EmitterOrigins[I]);
      end;
  end;
  SetLength(States, Length(Definitions.Emitters));
  for I := 0 to Length(States) - 1 do Visit(I, False);
  for I := 0 to Length(States) - 1 do States[I] := 0;
  for I := 0 to Length(Definitions.Scopes) - 1 do
    if Definitions.Scopes[I].HasEmitters then
      for J := 0 to Length(Definitions.Scopes[I].EmitterNames) - 1 do
        Visit(EmitterIndex(Definitions.Scopes[I].EmitterNames[J]), True);
  for I := Length(EmitterOrder) - 1 downto 0 do
    if Definitions.Emitters[EmitterOrder[I]].Kind = emitterAsync then AddIndex(QueueOrder, EmitterOrder[I]);
  for I := 0 to Length(SinkOrder) - 1 do
    for J := 0 to I - 1 do
      if (Definitions.Sinks[SinkOrder[I]].Kind = sinkRollingFile) and
         (Definitions.Sinks[SinkOrder[J]].Kind = sinkRollingFile) and
         SameFileName(Definitions.Sinks[SinkOrder[I]].Path, Definitions.Sinks[SinkOrder[J]].Path) then
        raise ESlogConfig.Create('duplicate rolling path ' + Definitions.Sinks[SinkOrder[I]].Path + ': ' +
          Definitions.Sinks[SinkOrder[J]].Origin + ', ' + Definitions.Sinks[SinkOrder[I]].Origin);
end;
procedure TResolved.ResolveRoute(const ScopeName: string; out Route: TRoute);
var Name: string; I, J, Dot: Int; C: TScopeSpec; GotMinimum, GotEmitters: Boolean;
begin
  Name := ScopeName; GotMinimum := False; GotEmitters := False;
  SetLength(Route.EmitterIds, 0);
  while True do
  begin
    I := ScopeIndex(Name);
    if I >= 0 then
    begin
      C := Definitions.Scopes[I];
      if C.HasMinimum and not GotMinimum then begin Route.Minimum := C.Minimum; GotMinimum := True; end;
      if C.HasEmitters and not GotEmitters then
      begin
        SetLength(Route.EmitterIds, Length(C.EmitterNames));
        for J := 0 to Length(C.EmitterNames) - 1 do Route.EmitterIds[J] := EmitterIndex(C.EmitterNames[J]);
        GotEmitters := True;
      end;
    end;
    if (GotMinimum and GotEmitters) or (Name = '') then Exit;
    Dot := -1;
    for I := 0 to Length(Name) - 1 do if OrdAt(Name, I) = Ord('.') then Dot := I;
    if Dot < 0 then Name := '' else Name := Copy(Name, 0, Dot);
  end;
end;
procedure TResolved.BuildRoutes();
var I: Int;
begin
  ScopeIds := TDictionary<string, Int>.Create();
  SetLength(Routes, Length(Definitions.Scopes));
  for I := 0 to High(Definitions.Scopes) do
  begin
    ScopeIds.Add(Definitions.Scopes[I].Name, I);
    ResolveRoute(Definitions.Scopes[I].Name, Routes[I]);
  end;
end;

procedure TResolved.Lookup(const ScopeName: string; out Route: TRoute);
var Name: string; Index, Dot: Int;
begin
  Name := ScopeName;
  while not ScopeIds.TryGetValue(Name, Index) do
  begin
    Dot := Length(Name) - 1;
    while (Dot >= 0) and (Name[Dot] <> '.') do Dec(Dot);
    if Dot < 0 then Name := '' else Name := Copy(Name, 0, Dot);
  end;
  Route := Routes[Index];
end;

function ResolveSlog(const CodeLayers: TSlogLayers; const FileLayer: TSlogLayer;
  const BaseDirectory: string): TResolvedConfig;
var R: TResolved; I: Int;
begin
  R := TResolved.Create();
  for I := 0 to Length(CodeLayers) - 1 do R.Merge(CodeLayers[I], False);
  R.Merge(FileLayer, True);
  R.Validate(BaseDirectory);
  R.BuildRoutes();
  Result := R;
end;
end.
