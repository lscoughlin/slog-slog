(* Links two providers and writes through the one that registered first. *)
program ConsumerConflict;
uses App.Provider, Slog.Log, Slog.Api;
begin
  DefaultLogger().At(llInfo).Log(function(): string begin Result := 'conflict'; end);
end.
