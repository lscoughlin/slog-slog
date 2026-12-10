(* Appends complete lines to a size-limited file. Rotation numbers archives
   across restarts and prunes the oldest matching backups. *)
unit Slog.Rolling;

interface

uses SysUtils, Classes, Streams, Slog.Contracts;

type
  { Override these operations to exercise failures. The sink retains Ops. }
  TRollingFileOperations = class
  public
    procedure Open(const Path: string; out Stream: TFileOutputStream); virtual;
    function Rename(const Source, Destination: string): Boolean; virtual;
    function Write(Stream: TFileOutputStream; const Data: string): Int; virtual;
  end;

  TRollingFileSink = class(TLogSink)
  private
    FPath, FDirectory, FBase: string;
    FMaxBytes, FSize, FSequence: Int64;
    FBackups: Int;
    FStream: TFileOutputStream;
    FLock: TCriticalSection;
    FOps: TRollingFileOperations;
    FFault: string;
    FClosed: Boolean;
    procedure Discover();
    procedure Prune();
    procedure Rotate();
    procedure CheckOpen();
    procedure Fail(const Operation, Detail: string);
  public
    constructor Create(const Path: string; MaxBytes: Int64; Backups: Int); overload;
    constructor Create(const Path: string; MaxBytes: Int64; Backups: Int;
      Ops: TRollingFileOperations); overload;
    destructor Destroy; override;
    procedure WriteLine(const Line: string); override;
    procedure Flush(); override;
    procedure Close(); override;
  end;

implementation

uses IO.Files, Generics.Collections;

procedure TRollingFileOperations.Open(const Path: string; out Stream: TFileOutputStream);
begin
  Stream := TFileOutputStream.Create(Path, fmAppend);
end;

function TRollingFileOperations.Rename(const Source, Destination: string): Boolean;
begin
  Result := RenameFile(Source, Destination);
end;

function TRollingFileOperations.Write(Stream: TFileOutputStream; const Data: string): Int;
begin
  Result := Stream.Write(Pointer(Data), Length(Data));
end;

{ Parse only the complete numeric suffix, rejecting overflowing sequences. }
function ArchiveNumber(const Name, Base: string; out Number: Int64): Boolean;
var I, D: Int; Prefix: string;
begin
  Result := False;
  Prefix := Base + '.';
  if (Length(Name) <= Length(Prefix)) or
     (Copy(Name, 0, Length(Prefix)) <> Prefix) then Exit;
  Number := 0;
  for I := Length(Prefix) to Length(Name) - 1 do
  begin
    D := OrdAt(Name, I) - Ord('0');
    if (D < 0) or (D > 9) then Exit;
    if Number > (9223372036854775807 - D) div 10 then Exit;
    Number := Number * 10 + D;
  end;
  Result := True;
end;

constructor TRollingFileSink.Create(const Path: string; MaxBytes: Int64; Backups: Int);
begin
  Create(Path, MaxBytes, Backups, TRollingFileOperations.Create());
end;

constructor TRollingFileSink.Create(const Path: string; MaxBytes: Int64; Backups: Int;
  Ops: TRollingFileOperations);
begin
  if (Path = '') or (MaxBytes <= 0) or (Backups < 1) or (Ops = nil) then
    raise ESlogOutput.Create('Invalid rolling file configuration: ' + Path);
  FPath := Path;
  FMaxBytes := MaxBytes;
  FBackups := Backups;
  FOps := Ops;
  FLock := TCriticalSection.Create();
  FDirectory := ExtractFileDir(Path);
  if FDirectory = '' then FDirectory := '.';
  FBase := ExtractFileName(Path);
  try
    if not DirectoryExists(FDirectory) then
      if not ForceDirectories(FDirectory) then
        raise ESlogOutput.Create('Cannot create directory: ' + FDirectory);
    Discover();
    FOps.Open(FPath, FStream);
    FSize := FStream.Size();
    if FSize < 0 then raise ESlogOutput.Create('Cannot measure file: ' + FPath);
  except
    on E: Exception do
    begin
      if FStream <> nil then FStream.Close();
      raise ESlogOutput.Create('open ' + FPath + ': ' + E.Message);
    end;
  end;
end;

destructor TRollingFileSink.Destroy;
begin
  if FStream <> nil then FStream.Close();
  inherited Destroy();
end;

procedure TRollingFileSink.Discover();
var Entries: TList<TDirEntry>; I: Int; N: Int64; E: TDirEntry;
begin
  Entries := ListDirectory(FDirectory);
  for I := 0 to Entries.Count - 1 do
  begin
    E := Entries[I];
    if ArchiveNumber(E.Name, FBase, N) and (N > FSequence) then FSequence := N;
  end;
end;

procedure TRollingFileSink.Prune();
var Entries: TList<TDirEntry>; I, Count: Int; N, Lowest: Int64; E: TDirEntry; Victim: string;
begin
  Entries := ListDirectory(FDirectory);
  repeat
    Count := 0; Lowest := 9223372036854775807; Victim := '';
    for I := 0 to Entries.Count - 1 do
    begin
      E := Entries[I];
      if (E.Kind = fkFile) and ArchiveNumber(E.Name, FBase, N) then
      begin
        Count := Count + 1;
        if (Victim = '') or (N < Lowest) then
        begin Lowest := N; Victim := E.Name; end;
      end;
    end;
    if Count > FBackups then
    begin
      DeleteFile(FDirectory + '/' + Victim);
      if GetFileKind(FDirectory + '/' + Victim, False) <> fkNone then
        raise ESlogOutput.Create('Cannot prune ' + FDirectory + '/' + Victim);
      Entries := ListDirectory(FDirectory);
    end;
  until Count <= FBackups;
end;

procedure TRollingFileSink.Fail(const Operation, Detail: string);
begin
  FFault := Operation + ' ' + FPath + ': ' + Detail;
  raise ESlogOutput.Create(FFault);
end;

procedure TRollingFileSink.CheckOpen();
begin
  if FFault <> '' then raise ESlogOutput.Create(FFault);
  if FClosed then raise ESlogOutput.Create('closed ' + FPath);
end;

procedure TRollingFileSink.Rotate();
var Archive, S: string;
begin
  try
    FStream.Flush();
    FStream.Close();
    FStream := nil;
  except
    on E: Exception do Fail('close', E.Message);
  end;
  repeat
    if FSequence = 9223372036854775807 then Fail('rotate', 'archive sequence exhausted');
    FSequence := FSequence + 1;
    S := IntToStr(FSequence);
    while Length(S) < 6 do S := '0' + S;
    Archive := FPath + '.' + S;
  until GetFileKind(Archive, False) = fkNone;
  try
    if not FOps.Rename(FPath, Archive) then Fail('rename', 'to ' + Archive);
  except
    on E: Exception do Fail('rename', E.Message);
  end;
  try
    FOps.Open(FPath, FStream);
    FSize := FStream.Size();
    if FSize < 0 then Fail('reopen', 'cannot measure file');
  except
    on E: Exception do Fail('reopen', E.Message);
  end;
  try
    Prune();
  except
    on E: Exception do Fail('prune', E.Message);
  end;
end;

procedure TRollingFileSink.WriteLine(const Line: string);
var Data: string; N: Int64;
begin
  FLock.Enter();
  try
    CheckOpen();
    Data := Line + #10;
    N := Length(Data);
    if (FSize > 0) and ((FSize > FMaxBytes) or (N > FMaxBytes - FSize)) then Rotate();
    try
      if FOps.Write(FStream, Data) <> N then Fail('write', 'short write');
      FSize := FSize + N;
    except
      on E: Exception do Fail('write', E.Message);
    end;
  finally
    FLock.Leave();
  end;
end;

procedure TRollingFileSink.Flush();
begin
  FLock.Enter();
  try
    CheckOpen();
    try FStream.Flush(); except on E: Exception do Fail('flush', E.Message); end;
  finally FLock.Leave(); end;
end;

procedure TRollingFileSink.Close();
begin
  FLock.Enter();
  try
    if not FClosed then
    begin
      FClosed := True;
      if FStream <> nil then
      begin
        try FStream.Close(); except on E: Exception do Fail('close', E.Message); end;
        FStream := nil;
      end;
    end;
    if FFault <> '' then raise ESlogOutput.Create(FFault);
  finally FLock.Leave(); end;
end;

end.
