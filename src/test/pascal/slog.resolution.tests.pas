(* Checks inherited routes, TOML overrides, dependency validation and rolling paths. *)
unit Slog.Resolution.Tests;
interface
uses Blaise.Testing, Slog.Model;
type
  TSlogResolutionTests = class(TTestCase)
  published
    procedure TestInheritanceAndOverlay;
    procedure TestGraphAndPaths;
    procedure TestInvalidGraphs;
    procedure TestUnreachableAndDuplicatePaths;
  end;
implementation
uses SysUtils, Slog.Api, Slog.Resolve;
function Fixture(): TSlogLayer;
var L: TSlogLayer;
begin
  L := TSlogLayer.Create();
  SetLength(L.Layouts, 1); L.Layouts[0].Name := 'text'; L.Layouts[0].Origin := 'unit.layout';
  SetLength(L.Sinks, 1); L.Sinks[0].Name := 'file'; L.Sinks[0].Origin := 'unit.file';
  L.Sinks[0].Kind := sinkRollingFile; L.Sinks[0].Path := 'logs/../out.log';
  L.Sinks[0].MaxBytes := 10; L.Sinks[0].Backups := 1;
  SetLength(L.Emitters, 3);
  L.Emitters[0].Name := 'writer'; L.Emitters[0].Origin := 'unit.writer';
  L.Emitters[0].Kind := emitterWriter; L.Emitters[0].LayoutName := 'text'; L.Emitters[0].SinkName := 'file';
  L.Emitters[1].Name := 'inner'; L.Emitters[1].Origin := 'unit.inner';
  L.Emitters[1].Kind := emitterAsync; L.Emitters[1].InnerName := 'writer'; L.Emitters[1].Capacity := 2;
  L.Emitters[2].Name := 'outer'; L.Emitters[2].Origin := 'unit.outer';
  L.Emitters[2].Kind := emitterAsync; L.Emitters[2].InnerName := 'inner'; L.Emitters[2].Capacity := 2;
  SetLength(L.Scopes, 3);
  L.Scopes[0].Name := ''; L.Scopes[0].Origin := 'unit.root';
  L.Scopes[0].HasMinimum := True; L.Scopes[0].Minimum := llInfo;
  L.Scopes[0].HasEmitters := True; SetLength(L.Scopes[0].EmitterNames, 1); L.Scopes[0].EmitterNames[0] := 'writer';
  L.Scopes[1].Name := 'compiler'; L.Scopes[1].Origin := 'unit.compiler';
  L.Scopes[1].HasEmitters := True; SetLength(L.Scopes[1].EmitterNames, 2);
  L.Scopes[1].EmitterNames[0] := 'outer'; L.Scopes[1].EmitterNames[1] := 'inner';
  L.Scopes[2].Name := 'compiler.parser'; L.Scopes[2].Origin := 'unit.parser';
  L.Scopes[2].HasMinimum := True; L.Scopes[2].Minimum := llDebug;
  Result := L;
end;
procedure TSlogResolutionTests.TestInheritanceAndOverlay;
var L, Overlay: TSlogLayer; Layers: TSlogLayers; R: TResolvedConfig; Route: TRoute;
begin
  L := Fixture(); SetLength(Layers, 1); Layers[0] := L;
  Overlay := TSlogLayer.Create(); SetLength(Overlay.Scopes, 1);
  Overlay.Scopes[0].Name := 'compiler.parser'; Overlay.Scopes[0].Origin := 'file.parser';
  Overlay.Scopes[0].HasMinimum := True; Overlay.Scopes[0].Minimum := llWarn;
  R := ResolveSlog(Layers, Overlay, '/tmp/base');
  L.Scopes[1].EmitterNames[0] := 'writer';
  R.Lookup('compiler.parser.tokens', Route);
  AssertTrue('overlay level', Route.Minimum = llWarn);
  AssertEquals('inherited two destinations', 2, Length(Route.EmitterIds));
  AssertEquals('snapshot and ordering', 'outer', R.Definitions.Emitters[Route.EmitterIds[0]].Name);
  R.Lookup('compiler.parser2', Route);
  AssertTrue('component match', Route.Minimum = llInfo);
  AssertEquals('compiler attachment', 'outer', R.Definitions.Emitters[Route.EmitterIds[0]].Name);
  R.Lookup('Compiler.parser', Route);
  AssertEquals('case-sensitive root', 'writer', R.Definitions.Emitters[Route.EmitterIds[0]].Name);
  Overlay.Scopes[0].HasEmitters := True; SetLength(Overlay.Scopes[0].EmitterNames, 0);
  R := ResolveSlog(Layers, Overlay, '/tmp/base'); R.Lookup('compiler.parser.tokens', Route);
  AssertEquals('explicit mute', 0, Length(Route.EmitterIds));
end;
procedure TSlogResolutionTests.TestGraphAndPaths;
var L: TSlogLayer; Layers: TSlogLayers; R: TResolvedConfig;
begin
  L := Fixture(); SetLength(Layers, 1); Layers[0] := L;
  R := ResolveSlog(Layers, nil, '/tmp/base');
  AssertEquals('normalized path', '/tmp/base/out.log', R.Definitions.Sinks[0].Path);
  AssertEquals('child first', 'writer', R.Definitions.Emitters[R.EmitterOrder[0]].Name);
  AssertEquals('inner second', 'inner', R.Definitions.Emitters[R.EmitterOrder[1]].Name);
  AssertEquals('outer third', 'outer', R.Definitions.Emitters[R.EmitterOrder[2]].Name);
  AssertEquals('upstream queue first', 'outer', R.Definitions.Emitters[R.QueueOrder[0]].Name);
  AssertEquals('shared queue once', 2, Length(R.QueueOrder));
  AssertEquals('resolved layout', 0, R.Definitions.Emitters[0].LayoutId);
  AssertEquals('resolved sink', 0, R.Definitions.Emitters[0].SinkId);
  AssertEquals('resolved child', 1, R.Definitions.Emitters[2].InnerId);
end;
procedure TSlogResolutionTests.TestInvalidGraphs;
var L, Extra: TSlogLayer; Layers: TSlogLayers; R: TResolvedConfig; Msg: string;
begin
  L := Fixture(); SetLength(Layers, 1); Layers[0] := L;
  L.Emitters[1].InnerName := 'outer'; Msg := '';
  try R := ResolveSlog(Layers, nil, '/tmp'); except on E: Exception do Msg := E.Message; end;
  AssertTrue('cycle chain', Pos('inner -> outer -> inner', Msg) > 0);
  L.Emitters[1].InnerName := 'writer'; L.Emitters[0].LayoutName := 'missing'; Msg := '';
  try R := ResolveSlog(Layers, nil, '/tmp'); except on E: Exception do Msg := E.Message; end;
  AssertTrue('missing ref and origin', (Pos('missing', Msg) > 0) and (Pos('unit.writer', Msg) > 0));
  L.Emitters[0].LayoutName := 'text';
  Extra := TSlogLayer.Create(); SetLength(Extra.Scopes, 1); Extra.Scopes[0].Name := '';
  Extra.Scopes[0].HasMinimum := True; Extra.Scopes[0].Origin := 'other.root';
  SetLength(Layers, 2); Layers[1] := Extra; Msg := '';
  try R := ResolveSlog(Layers, nil, '/tmp'); except on E: Exception do Msg := E.Message; end;
  AssertTrue('both conflicting origins', (Pos('unit.root', Msg) > 0) and (Pos('other.root', Msg) > 0));
end;
procedure TSlogResolutionTests.TestUnreachableAndDuplicatePaths;
var L: TSlogLayer; Layers: TSlogLayers; R: TResolvedConfig; Msg: string;
begin
  L := Fixture(); SetLength(Layers, 1); Layers[0] := L;
  SetLength(L.Emitters, 4); L.Emitters[3].Name := 'unused'; L.Emitters[3].Origin := 'unit.unused';
  L.Emitters[3].Kind := emitterWriter; L.Emitters[3].LayoutName := 'missing'; L.Emitters[3].SinkName := 'file';
  Msg := '';
  try R := ResolveSlog(Layers, nil, '/tmp'); except on E: Exception do Msg := E.Message; end;
  AssertTrue('validate unused nodes', (Pos('missing', Msg) > 0) and (Pos('unit.unused', Msg) > 0));
  L.Emitters[3].LayoutName := 'text'; L.Emitters[3].SinkName := 'other';
  SetLength(L.Sinks, 2); L.Sinks[1] := L.Sinks[0]; L.Sinks[1].Name := 'other';
  L.Sinks[1].Path := './out.log'; L.Sinks[1].Origin := 'unit.other';
  R := ResolveSlog(Layers, nil, '/tmp');
  AssertEquals('unused sink omitted', 1, Length(R.SinkOrder));
  SetLength(L.Scopes[0].EmitterNames, 2); L.Scopes[0].EmitterNames[1] := 'unused';
  Msg := '';
  try R := ResolveSlog(Layers, nil, '/tmp'); except on E: Exception do Msg := E.Message; end;
  AssertTrue('duplicate resolved paths', (Pos('duplicate rolling path', Msg) >= 0) and (Pos('unit.other', Msg) > 0));
  L.Scopes[0].HasMinimum := False; Msg := '';
  try R := ResolveSlog(Layers, nil, '/tmp'); except on E: Exception do Msg := E.Message; end;
  AssertTrue('root completeness', Pos('root scope requires', Msg) >= 0);
end;
initialization
  RegisterTest(TSlogResolutionTests);
end.
