program test_knowledge_ingest;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uKnowledgeIngest,
  uSqliteKnowledgeSchemaProbe;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-ingestdb-' +
    IntToStr(GetProcessID);
end;

function TempWorkspaceRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-ingestws-' +
    IntToStr(GetProcessID);
  ForceDirectories(Result);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function WorkspaceDbPath(const AWsId: string): string;
begin
  Result := TAppDatabase.ConfigRoot + 'workspaces' + PathDelim + AWsId + PathDelim +
    'workspace.db';
end;

type
  TFakeKnowledgeStore = class(TInterfacedObject, IKnowledgeStore)
  private
    FJob: TIngestJobRow;
    FHasJob: Boolean;
    FInWrite: Boolean;
    FWriteGetJobN: Integer;
    FUpsertChunkCount: Integer;
  public
    constructor Create;
    property UpsertChunkCount: Integer read FUpsertChunkCount;
    procedure BeginWrite;
    procedure CommitWrite;
    procedure RollbackWrite;
    procedure UpsertSource(const AId, AKind, AUri, AConfigJson: string);
    function FindDocumentByLoc(const ASourceId, ALoc: string;
      out ADocumentId, AContentHash: string): Boolean;
    procedure UpsertDocument(const AId, ASourceId, ATitle, ALoc, AContentHash: string);
    procedure ListSources(AIds, AKinds, AUris: TStringList);
    procedure DeleteSource(const ASourceId: string);
    procedure HideSource(const ASourceId: string);
    function GetSourceConfig(const ASourceId: string; out AConfigJson: string): Boolean;
    procedure ListDocuments(const ASourceId: string; AIds, ATitles, ALocs: TStringList);
    function FindDocument(const ADocumentId: string; out ATitle, ALoc: string): Boolean;
    procedure ListChunks(const ADocumentId: string; out AChunks: TKnowledgeChunkRows);
    function UpsertChunk(const AChunk: TKnowledgeChunkRow): string;
    procedure DeleteChunk(const AChunkId: string);
    procedure DeleteEmbeddingsForChunk(const AChunkId: string);
    function GetEmbedding(const AChunkId: string; out AModelId: string;
      out ADim, ANormalized: Integer; out ABlob: TEmbeddingBlob): Boolean;
    procedure UpsertEmbedding(const AChunkId, AModelId: string;
      ADim, ANormalized: Integer; const ABlob: TEmbeddingBlob);
    procedure InsertJob(const AJob: TIngestJobRow);
    procedure UpdateJob(const AJob: TIngestJobRow);
    function GetJob(const AJobId: string; out AJob: TIngestJobRow): Boolean;
  end;

constructor TFakeKnowledgeStore.Create;
begin
  inherited Create;
  FHasJob := False;
  FInWrite := False;
  FWriteGetJobN := 0;
  FUpsertChunkCount := 0;
end;

procedure TFakeKnowledgeStore.BeginWrite;
begin
  if FInWrite then
    raise Exception.Create('write already open');
  FInWrite := True;
  FWriteGetJobN := 0;
end;

procedure TFakeKnowledgeStore.CommitWrite;
begin
  FInWrite := False;
end;

procedure TFakeKnowledgeStore.RollbackWrite;
begin
  FInWrite := False;
end;

procedure TFakeKnowledgeStore.UpsertSource(const AId, AKind, AUri, AConfigJson: string);
begin
end;

function TFakeKnowledgeStore.FindDocumentByLoc(const ASourceId, ALoc: string;
  out ADocumentId, AContentHash: string): Boolean;
begin
  Result := False;
  ADocumentId := '';
  AContentHash := '';
end;

procedure TFakeKnowledgeStore.UpsertDocument(const AId, ASourceId, ATitle, ALoc,
  AContentHash: string);
begin
end;

procedure TFakeKnowledgeStore.ListSources(AIds, AKinds, AUris: TStringList);
begin
end;

procedure TFakeKnowledgeStore.DeleteSource(const ASourceId: string);
begin
end;

procedure TFakeKnowledgeStore.HideSource(const ASourceId: string);
begin
end;

function TFakeKnowledgeStore.GetSourceConfig(const ASourceId: string;
  out AConfigJson: string): Boolean;
begin
  Result := False;
  AConfigJson := '';
end;

procedure TFakeKnowledgeStore.ListDocuments(const ASourceId: string;
  AIds, ATitles, ALocs: TStringList);
begin
end;

function TFakeKnowledgeStore.FindDocument(const ADocumentId: string;
  out ATitle, ALoc: string): Boolean;
begin
  Result := False;
  ATitle := '';
  ALoc := '';
end;

procedure TFakeKnowledgeStore.ListChunks(const ADocumentId: string;
  out AChunks: TKnowledgeChunkRows);
begin
  SetLength(AChunks, 0);
end;

function TFakeKnowledgeStore.UpsertChunk(const AChunk: TKnowledgeChunkRow): string;
begin
  Inc(FUpsertChunkCount);
  Result := AChunk.Id;
end;

procedure TFakeKnowledgeStore.DeleteChunk(const AChunkId: string);
begin
end;

procedure TFakeKnowledgeStore.DeleteEmbeddingsForChunk(const AChunkId: string);
begin
end;

function TFakeKnowledgeStore.GetEmbedding(const AChunkId: string;
  out AModelId: string; out ADim, ANormalized: Integer;
  out ABlob: TEmbeddingBlob): Boolean;
begin
  Result := False;
  AModelId := '';
  ADim := 0;
  ANormalized := 0;
  SetLength(ABlob, 0);
end;

procedure TFakeKnowledgeStore.UpsertEmbedding(const AChunkId, AModelId: string;
  ADim, ANormalized: Integer; const ABlob: TEmbeddingBlob);
begin
end;

procedure TFakeKnowledgeStore.InsertJob(const AJob: TIngestJobRow);
begin
  FJob := AJob;
  FHasJob := True;
end;

procedure TFakeKnowledgeStore.UpdateJob(const AJob: TIngestJobRow);
begin
  FJob := AJob;
  FHasJob := True;
end;

function TFakeKnowledgeStore.GetJob(const AJobId: string; out AJob: TIngestJobRow): Boolean;
begin
  if not FHasJob then
    Exit(False);
  AJob := FJob;
  if FInWrite then begin
    Inc(FWriteGetJobN);
    if FWriteGetJobN >= 2 then
      AJob.Cancelled := True;
  end;
  Result := True;
end;

function LongZephyrBody(const APrefix: string): string;
begin
  Result := APrefix;
  while Length(Result) <= 1200 do
    Result := Result + 'ZephyrToken ';
end;

procedure SaveTextFile(const APath, AContent: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Text := AContent;
    ForceDirectories(ExtractFilePath(APath));
    SL.SaveToFile(APath);
  finally
    SL.Free;
  end;
end;

procedure TestFileIngestAndReingest(const WsRoot: string);
const
  WsId = 'test-ws-ingest';
var
  Store: IKnowledgeStore;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  DocId, DocHash: string;
  Chunks: TKnowledgeChunkRows;
  DbPath, FilePath, Body, ChunkId0, ChunkId1, Hash0Before: string;
  Blob: array[0..0] of Byte;
begin
  DbPath := WorkspaceDbPath(WsId);
  FilePath := IncludeTrailingPathDelimiter(WsRoot) + 'notes' + PathDelim + 'a.md';
  Body := LongZephyrBody('');
  SaveTextFile(FilePath, Body);

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'file';
    Req.Locator := 'notes/a.md';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or (Job.Status <> 'done') then
      Fail('First ingest status expected done, got ' + Job.Status);

    Store := TAppDatabase.KnowledgeStore(WsId);
    if not Store.FindDocumentByLoc('file:notes/a.md', 'notes/a.md', DocId, DocHash) then
      Fail('Document not found after ingest');
    Store.ListChunks(DocId, Chunks);
    if Length(Chunks) <> 2 then
      Fail(Format('Expected 2 chunks, got %d', [Length(Chunks)]));
    ChunkId0 := Chunks[0].Id;
    ChunkId1 := Chunks[1].Id;
    Hash0Before := Chunks[0].ContentHash;

    if ProbeFtsCount(DbPath, 'ZephyrToken') < 1 then
      Fail('FTS ZephyrToken count expected >= 1');

    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or (Job.Status <> 'done') then
      Fail('Second ingest expected done');
    Store.ListChunks(DocId, Chunks);
    if (Chunks[0].Id <> ChunkId0) or (Chunks[1].Id <> ChunkId1) then
      Fail('Chunk ids changed on unchanged re-ingest');

    Blob[0] := $AB;
    ProbeInsertEmbedding(DbPath, ChunkId0, 'm', 1, 1, Blob);
    if not ProbeEmbeddingExists(DbPath, ChunkId0) then
      Fail('Embedding should exist after probe insert');

    Body := LongZephyrBody('Changed ');
    SaveTextFile(FilePath, Body);
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or (Job.Status <> 'done') then
      Fail('Third ingest expected done');
    Store.ListChunks(DocId, Chunks);
    if Chunks[0].ContentHash = Hash0Before then
      Fail('First chunk hash should change after file edit');
    if ProbeEmbeddingExists(DbPath, ChunkId0) then
      Fail('Embedding should be removed when chunk text changes');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestInvalidPath(const WsRoot: string);
const
  WsId = 'test-ws-ingest';
var
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  DocId, Hash: string;
  SecretPath: string;
begin
  SecretPath := IncludeTrailingPathDelimiter(ExtractFileDir(WsRoot)) + 'lca-ingest-secret.txt';
  SaveTextFile(SecretPath, 'secret');

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'file';
    Req.Locator := '../lca-ingest-secret.txt';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or (Job.Status <> 'error') then
      Fail('Path escape expected error status');
    if Pos('../lca-ingest-secret.txt', Job.ErrorMessage) = 0 then
      Fail('Error should contain relative locator');
    if Pos(WsRoot, Job.ErrorMessage) > 0 then
      Fail('Error must not contain workspace root path');

    Store := TAppDatabase.KnowledgeStore(WsId);
    if Store.FindDocumentByLoc('file:../lca-ingest-secret.txt', '../lca-ingest-secret.txt',
      DocId, Hash) then
      Fail('Document should not exist for invalid path');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestOversizedFile(const WsRoot: string);
const
  WsId = 'test-ws-ingest';
  MaxPlus = 2 * 1024 * 1024 + 1;
var
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  DocId, Hash: string;
  Chunks: TKnowledgeChunkRows;
  FilePath: string;
  FS: TFileStream;
  Buf: array[0..8191] of Byte;
  Remaining, N: Integer;
begin
  FilePath := IncludeTrailingPathDelimiter(WsRoot) + 'notes' + PathDelim + 'big.txt';
  ForceDirectories(ExtractFilePath(FilePath));
  FS := TFileStream.Create(FilePath, fmCreate);
  try
    FillChar(Buf, SizeOf(Buf), Ord('a'));
    Remaining := MaxPlus;
    while Remaining > 0 do begin
      N := Remaining;
      if N > SizeOf(Buf) then
        N := SizeOf(Buf);
      FS.WriteBuffer(Buf[0], N);
      Dec(Remaining, N);
    end;
  finally
    FS.Free;
  end;

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'file';
    Req.Locator := 'notes/big.txt';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or (Job.Status <> 'error') then
      Fail('Oversized file expected error');
    Store := TAppDatabase.KnowledgeStore(WsId);
    if Store.FindDocumentByLoc('file:notes/big.txt', 'notes/big.txt', DocId, Hash) then begin
      Store.ListChunks(DocId, Chunks);
      if Length(Chunks) <> 0 then
        Fail('Oversized file should not create chunks');
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestCancelBetweenChunks;
var
  Fake: TFakeKnowledgeStore;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Body: string;
begin
  Fake := TFakeKnowledgeStore.Create;
  Ingest := CreateLocalKnowledgeIngestWithStore(Fake);
  Body := '';
  while Length(Body) <= 1200 do
    Body := Body + 'x';
  FillChar(Req, SizeOf(Req), 0);
  Req.Kind := 'text';
  Req.Text := Body;
  JobId := Ingest.Start('', Req);
  if not Ingest.GetJob('', JobId, Job) or (Job.Status <> 'cancelled') then
    Fail('Cancel between chunks expected cancelled status');
  if Fake.UpsertChunkCount <> 1 then
    Fail(Format('Expected 1 UpsertChunk, got %d', [Fake.UpsertChunkCount]));
end;

procedure TestDeleteSourceRemovesFts(const WsRoot: string);
const
  WsId = 'test-ws-delete';
var
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  DbPath: string;
  DocIds, Titles, Locs: TStringList;
begin
  DbPath := WorkspaceDbPath(WsId);
  SaveTextFile(IncludeTrailingPathDelimiter(WsRoot) + 'notes.md',
    LongZephyrBody('ZephyrDeleteToken '));

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'file';
    Req.Locator := 'notes.md';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or (Job.Status <> 'done') then
      Fail('Delete test ingest expected done');
    if ProbeFtsCount(DbPath, 'ZephyrDeleteToken') < 1 then
      Fail('FTS ZephyrDeleteToken expected >= 1 before delete');

    Store := TAppDatabase.KnowledgeStore(WsId);
    Store.DeleteSource('file:notes.md');
    if ProbeFtsCount(DbPath, 'ZephyrDeleteToken') <> 0 then
      Fail('FTS ZephyrDeleteToken expected 0 after delete');
    DocIds := TStringList.Create;
    Titles := TStringList.Create;
    Locs := TStringList.Create;
    try
      Store.ListDocuments('file:notes.md', DocIds, Titles, Locs);
      if DocIds.Count <> 0 then
        Fail('ListDocuments expected no rows after delete');
    finally
      DocIds.Free;
      Titles.Free;
      Locs.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestIngestUnitHygiene;
var
  Path, Src: string;
  SL: TStringList;
begin
  Path := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../uKnowledgeIngest.pas');
  if not FileExists(Path) then
    Fail('uKnowledgeIngest.pas not found at ' + Path);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Src := LowerCase(SL.Text);
    if Pos('fphttpclient', Src) > 0 then
      Fail('uKnowledgeIngest must not reference fphttpclient');
    if Pos('opensslsockets', Src) > 0 then
      Fail('uKnowledgeIngest must not reference opensslsockets');
  finally
    SL.Free;
  end;
end;

var
  WsRoot: string;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TestFileIngestAndReingest(WsRoot);
  TestInvalidPath(WsRoot);
  TestOversizedFile(WsRoot);
  TestCancelBetweenChunks;
  TestDeleteSourceRemovesFts(WsRoot);
  TestIngestUnitHygiene;
  WriteLn('Knowledge ingest tests passed.');
end.