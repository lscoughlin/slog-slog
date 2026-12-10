(* Checks copied configuration definitions and collection of registered contributors. *)
unit Slog.Builder.Tests;
interface
uses Blaise.Testing;
type
  TSlogBuilderTests = class(TTestCase)
  published
    procedure TestDefinitionsAndCopies;
    procedure TestRegistry;
  end;
implementation
uses Slog.Api, Slog.Contracts, Slog.Model, Slog.Builder, Slog.Registry, SysUtils;
var FailCallback: Boolean;
procedure First(const Config: TSlogConfig);
begin
  Config.SetMinimum('parser', llDebug);
  if FailCallback then raise Exception.Create('fixture failure');
end;
procedure Second(const Config: TSlogConfig);
begin
  Config.SetEmitters('parser', ['one', 'two']);
end;
procedure TSlogBuilderTests.TestDefinitionsAndCopies;
var Layer: TSlogLayer; C: TSlogConfig; Values: array of string;
begin
  Layer := TSlogLayer.Create(); C := TConfigCollector.Create('unit-a', Layer);
  SetLength(Values, 2); Values[0] := 'first'; Values[1] := 'second';
  C.JsonLinesLayout('json', Values); C.SetEmitters('x', Values);
  Values[0] := 'changed';
  C.TextLayout('text', '{text}'); C.ConsoleSink('console', csStdErr);
  C.RollingFileSink('file', 'a', 100, 2); C.Writer('writer', 'text', 'console');
  C.Async('async', 'writer', 3, qoDropNewest); C.SetMinimum('x', llWarn);
  C.SetEmitters('muted', []);
  AssertEquals('copied keys', 'first', Layer.Layouts[0].ContextKeys[0]);
  AssertEquals('copied routes', 'first', Layer.Scopes[0].EmitterNames[0]);
  AssertEquals('ordered routes', 'second', Layer.Scopes[0].EmitterNames[1]);
  AssertTrue('text kind', Layer.Layouts[1].Kind = layoutText);
  AssertTrue('console stream', Layer.Sinks[0].Stream = csStdErr);
  AssertTrue('file size', Layer.Sinks[1].MaxBytes = 100);
  AssertEquals('writer sink', 'console', Layer.Emitters[0].SinkName);
  AssertTrue('async policy', Layer.Emitters[1].Overflow = qoDropNewest);
  AssertTrue('minimum present', Layer.Scopes[1].HasMinimum and not Layer.Scopes[1].HasEmitters);
  AssertTrue('empty explicit', Layer.Scopes[2].HasEmitters and (Length(Layer.Scopes[2].EmitterNames) = 0));
  AssertEquals('origin', 'unit-a', Layer.Scopes[1].Origin);
end;
procedure TSlogBuilderTests.TestRegistry;
var A, B: TSlogLayers; Caught: string; Registry: TConfigRegistry;
begin
  Registry := TConfigRegistry.Create();
  Registry.RegisterUnit('first', @First); Registry.RegisterUnit('second', @Second);
  Caught := '';
  try Registry.RegisterUnit('first', @First); except on E: Exception do Caught := E.Message; end;
  AssertTrue('duplicate names rejected', Pos('first', Caught) >= 0);
  A := Registry.Collect(); B := Registry.Collect();
  AssertTrue('two layers', Length(A) = 2);
  AssertTrue('independent layers', A[0] <> B[0]);
  AssertEquals('minimum owner', 'first', A[0].Scopes[0].Origin);
  AssertEquals('emitter owner', 'second', A[1].Scopes[0].Origin);
  FailCallback := True; Caught := '';
  try A := Registry.Collect(); except on E: Exception do Caught := E.Message; end;
  FailCallback := False;
  AssertTrue('callback failure identifies unit', Pos('first', Caught) >= 0);
  A := Registry.Collect();
  AssertTrue('subsequent collection succeeds', Length(A) = 2);
end;
initialization
  RegisterTest(TSlogBuilderTests);
end.
