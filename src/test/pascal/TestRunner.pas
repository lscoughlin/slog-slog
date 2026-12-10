(* Runs the registered logging API and backend suites and returns their status. *)
program TestRunner;

uses
  Blaise.Testing.Runner.Text,
  Slog.Tests,
  Slog.Admission.Tests,
  Slog.Builder.Tests,
  Slog.Toml.Tests,
  Slog.Resolution.Tests,
  Slog.Layouts.Tests,
  Slog.WriterConsole.Tests,
  Slog.Rolling.Tests,
  Slog.Async.Tests,
  Slog.Runtime.Tests,
  Slog.Activation.Tests;

var
  Status: Int;

begin
  Status := RunAll();
  { Return normally on success so Blaise runs unit finalizers. }
  if Status <> 0 then Halt(Status);
end.
