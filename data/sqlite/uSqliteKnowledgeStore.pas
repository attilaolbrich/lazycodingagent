unit uSqliteKnowledgeStore;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteKnowledgeStore = class(TInterfacedObject, IKnowledgeStore)
  private
    FDb: PSqlite3;
    FWriteOpen: Boolean;
    function IsoTimestampNow: string;
    procedure ValidateJobStatus(const AStatus: string);
  public
    constructor Create(ADb: PSqlite3);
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

implementation

uses
  SysUtils, uSqliteCheck;

function ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
var
  P: PAnsiChar;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P <> nil then
    Result := string(P)
  else
    Result := '';
end;

constructor TSqliteKnowledgeStore.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteKnowledgeStore requires an open database');
  FDb := ADb;
  FWriteOpen := False;
end;

function TSqliteKnowledgeStore.IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now);
end;

procedure TSqliteKnowledgeStore.ValidateJobStatus(const AStatus: string);
begin
  if not ((AStatus = 'queued') or (AStatus = 'running') or (AStatus = 'done') or
          (AStatus = 'error') or (AStatus = 'cancelled')) then
    raise Exception.Create('Invalid ingest job status: ' + AStatus);
end;

procedure TSqliteKnowledgeStore.BeginWrite;
var
  Err: PAnsiChar;
begin
  if FWriteOpen then
    raise Exception.Create('Knowledge store write transaction already open');
  Err := nil;
  SqliteCheck(sqlite3_exec(FDb, 'BEGIN IMMEDIATE;', nil, nil, @Err), FDb,
    'knowledge begin write');
  if Err <> nil then sqlite3_free(Err);
  FWriteOpen := True;
end;

procedure TSqliteKnowledgeStore.CommitWrite;
var
  Err: PAnsiChar;
begin
  if not FWriteOpen then
    raise Exception.Create('No knowledge store write transaction');
  Err := nil;
  SqliteCheck(sqlite3_exec(FDb, 'COMMIT;', nil, nil, @Err), FDb, 'knowledge commit');
  if Err <> nil then sqlite3_free(Err);
  FWriteOpen := False;
end;

procedure TSqliteKnowledgeStore.RollbackWrite;
var
  Err: PAnsiChar;
begin
  if not FWriteOpen then Exit;
  Err := nil;
  sqlite3_exec(FDb, 'ROLLBACK;', nil, nil, @Err);
  if Err <> nil then sqlite3_free(Err);
  FWriteOpen := False;
end;

procedure TSqliteKnowledgeStore.UpsertSource(const AId, AKind, AUri, AConfigJson: string);
var
  Stmt: PSqlite3Stmt;
  Ts, Config: string;
begin
  Ts := IsoTimestampNow;
  Config := Trim(AConfigJson);
  if Config = '' then
    Config := '{}';
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO knowledge_sources(id, kind, uri, config_json, enabled, updated_at) ' +
    'VALUES(?1,?2,?3,?4, 1, ?5) ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, ' +
    'uri=excluded.uri, config_json=excluded.config_json, updated_at=excluded.updated_at',
    -1, @Stmt, nil), FDb, 'upsert source');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AKind)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AUri)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(Config)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(Ts)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'upsert source');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteKnowledgeStore.FindDocumentByLoc(const ASourceId, ALoc: string;
  out ADocumentId, AContentHash: string): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  ADocumentId := '';
  AContentHash := '';
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, content_hash FROM documents WHERE source_id=?1 AND loc=?2',
    -1, @Stmt, nil), FDb, 'find document');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ALoc)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if sqlite3_step(Stmt) <> SQLITE_ROW then Exit;
    ADocumentId := ColumnText(Stmt, 0);
    AContentHash := ColumnText(Stmt, 1);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.UpsertDocument(const AId, ASourceId, ATitle, ALoc,
  AContentHash: string);
var
  Stmt: PSqlite3Stmt;
  Ts: string;
begin
  Ts := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO documents(id, source_id, title, loc, content_hash, fetched_at) ' +
    'VALUES(?1,?2,?3,?4,?5,?6) ON CONFLICT(id) DO UPDATE SET title=excluded.title, ' +
    'loc=excluded.loc, content_hash=excluded.content_hash, fetched_at=excluded.fetched_at',
    -1, @Stmt, nil), FDb, 'upsert document');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(ATitle)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(ALoc)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(AContentHash)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Ts)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'upsert document');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.ListChunks(const ADocumentId: string;
  out AChunks: TKnowledgeChunkRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(AChunks, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, document_id, chunk_index, text, loc_detail, content_hash FROM chunks ' +
    'WHERE document_id=?1 ORDER BY chunk_index',
    -1, @Stmt, nil), FDb, 'list chunks');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ADocumentId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      SetLength(AChunks, N + 1);
      AChunks[N].Id := ColumnText(Stmt, 0);
      AChunks[N].DocumentId := ColumnText(Stmt, 1);
      AChunks[N].ChunkIndex := sqlite3_column_int(Stmt, 2);
      AChunks[N].Text := ColumnText(Stmt, 3);
      AChunks[N].LocDetail := ColumnText(Stmt, 4);
      AChunks[N].ContentHash := ColumnText(Stmt, 5);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteKnowledgeStore.UpsertChunk(const AChunk: TKnowledgeChunkRow): string;
var
  Stmt: PSqlite3Stmt;
  ExistingId, ExistingHash: string;
  Found: Boolean;
begin
  Found := False;
  ExistingId := '';
  ExistingHash := '';
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, content_hash FROM chunks WHERE document_id=?1 AND chunk_index=?2',
    -1, @Stmt, nil), FDb, 'find chunk');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunk.DocumentId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_int(Stmt, 2, AChunk.ChunkIndex), FDb, 'bind');
    if sqlite3_step(Stmt) = SQLITE_ROW then begin
      Found := True;
      ExistingId := ColumnText(Stmt, 0);
      ExistingHash := ColumnText(Stmt, 1);
      if ExistingHash = AChunk.ContentHash then
        Exit(ExistingId);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;

  if not Found then begin
    SqliteCheck(sqlite3_prepare_v2(FDb,
      'INSERT INTO chunks(id, document_id, chunk_index, text, loc_detail, content_hash) ' +
      'VALUES(?1,?2,?3,?4,?5,?6)',
      -1, @Stmt, nil), FDb, 'insert chunk');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunk.Id)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AChunk.DocumentId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_int(Stmt, 3, AChunk.ChunkIndex), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(AChunk.Text)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(AChunk.LocDetail)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(AChunk.ContentHash)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteStepDone(sqlite3_step(Stmt), FDb, 'insert chunk');
    finally
      sqlite3_finalize(Stmt);
    end;
    Result := AChunk.Id;
  end else begin
    SqliteCheck(sqlite3_prepare_v2(FDb,
      'UPDATE chunks SET text=?2, loc_detail=?3, content_hash=?4 WHERE id=?1',
      -1, @Stmt, nil), FDb, 'update chunk');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ExistingId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AChunk.Text)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AChunk.LocDetail)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(AChunk.ContentHash)), -1,
        SQLITE_TRANSIENT), FDb, 'bind');
      SqliteStepDone(sqlite3_step(Stmt), FDb, 'update chunk');
    finally
      sqlite3_finalize(Stmt);
    end;
    Result := ExistingId;
  end;
end;

procedure TSqliteKnowledgeStore.DeleteChunk(const AChunkId: string);
var
  Stmt: PSqlite3Stmt;
begin
  SqliteCheck(sqlite3_prepare_v2(FDb, 'DELETE FROM chunks WHERE id=?1', -1, @Stmt, nil),
    FDb, 'delete chunk');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'delete chunk');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteKnowledgeStore.GetEmbedding(const AChunkId: string;
  out AModelId: string; out ADim, ANormalized: Integer;
  out ABlob: TEmbeddingBlob): Boolean;
var
  Stmt: PSqlite3Stmt;
  BlobPtr: Pointer;
  BlobLen: Integer;
begin
  Result := False;
  AModelId := '';
  ADim := 0;
  ANormalized := 0;
  SetLength(ABlob, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT model_id, dim, normalized, embedding_blob FROM chunk_embeddings WHERE chunk_id=?1',
    -1, @Stmt, nil), FDb, 'get embedding');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if sqlite3_step(Stmt) <> SQLITE_ROW then Exit;
    AModelId := ColumnText(Stmt, 0);
    ADim := sqlite3_column_int(Stmt, 1);
    ANormalized := sqlite3_column_int(Stmt, 2);
    BlobLen := sqlite3_column_bytes(Stmt, 3);
    BlobPtr := sqlite3_column_blob(Stmt, 3);
    SetLength(ABlob, BlobLen);
    if BlobLen > 0 then
      Move(BlobPtr^, ABlob[0], BlobLen);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.UpsertEmbedding(const AChunkId, AModelId: string;
  ADim, ANormalized: Integer; const ABlob: TEmbeddingBlob);
var
  Stmt: PSqlite3Stmt;
begin
  if Length(ABlob) <> ADim * SizeOf(Single) then
    raise Exception.Create('UpsertEmbedding: blob length does not match dim');
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO chunk_embeddings(chunk_id, model_id, dim, normalized, embedding_blob) ' +
    'VALUES(?1,?2,?3,?4,?5) ON CONFLICT(chunk_id) DO UPDATE SET ' +
    'model_id=excluded.model_id, dim=excluded.dim, normalized=excluded.normalized, ' +
    'embedding_blob=excluded.embedding_blob',
    -1, @Stmt, nil), FDb, 'upsert embedding');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AModelId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_int(Stmt, 3, ADim), FDb, 'bind');
    SqliteCheck(sqlite3_bind_int(Stmt, 4, ANormalized), FDb, 'bind');
    if Length(ABlob) > 0 then
      SqliteCheck(sqlite3_bind_blob(Stmt, 5, @ABlob[0], Length(ABlob), SQLITE_TRANSIENT),
        FDb, 'bind blob')
    else
      SqliteCheck(sqlite3_bind_blob(Stmt, 5, nil, 0, SQLITE_TRANSIENT), FDb, 'bind blob');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'upsert embedding');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.DeleteEmbeddingsForChunk(const AChunkId: string);
var
  Stmt: PSqlite3Stmt;
begin
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'DELETE FROM chunk_embeddings WHERE chunk_id=?1', -1, @Stmt, nil), FDb,
    'delete embeddings');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'delete embeddings');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.InsertJob(const AJob: TIngestJobRow);
var
  Stmt: PSqlite3Stmt;
  Ts: string;
  CancelInt: Integer;
  SrcBind: PAnsiChar;
  SrcUtf8: UTF8String;
begin
  ValidateJobStatus(AJob.Status);
  if AJob.Cancelled then CancelInt := 1 else CancelInt := 0;
  Ts := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO ingest_jobs(id, source_id, status, cursor_json, error_message, ' +
    'cancelled, updated_at) VALUES(?1,?2,?3, ''{}'', ?4, ?5, ?6)',
    -1, @Stmt, nil), FDb, 'insert job');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AJob.Id)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if Trim(AJob.SourceId) = '' then
      SqliteCheck(sqlite3_bind_text(Stmt, 2, '', -1, SQLITE_TRANSIENT), FDb, 'bind')
    else begin
      SrcUtf8 := UTF8Encode(AJob.SourceId);
      SrcBind := PAnsiChar(SrcUtf8);
      SqliteCheck(sqlite3_bind_text(Stmt, 2, SrcBind, -1, SQLITE_TRANSIENT), FDb, 'bind');
    end;
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AJob.Status)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(AJob.ErrorMessage)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_int(Stmt, 5, CancelInt), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Ts)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'insert job');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.UpdateJob(const AJob: TIngestJobRow);
var
  Stmt: PSqlite3Stmt;
  Ts: string;
  CancelInt: Integer;
  SrcUtf8: UTF8String;
begin
  ValidateJobStatus(AJob.Status);
  if AJob.Cancelled then CancelInt := 1 else CancelInt := 0;
  Ts := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE ingest_jobs SET source_id=?2, status=?3, error_message=?4, cancelled=?5, ' +
    'updated_at=?6 WHERE id=?1',
    -1, @Stmt, nil), FDb, 'update job');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AJob.Id)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if Trim(AJob.SourceId) = '' then
      SqliteCheck(sqlite3_bind_text(Stmt, 2, '', -1, SQLITE_TRANSIENT), FDb, 'bind')
    else begin
      SrcUtf8 := UTF8Encode(AJob.SourceId);
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(SrcUtf8), -1, SQLITE_TRANSIENT),
        FDb, 'bind');
    end;
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AJob.Status)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(AJob.ErrorMessage)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteCheck(sqlite3_bind_int(Stmt, 5, CancelInt), FDb, 'bind');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Ts)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'update job');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.ListSources(AIds, AKinds, AUris: TStringList);
var
  Stmt: PSqlite3Stmt;
begin
  if (AIds = nil) or (AKinds = nil) or (AUris = nil) then
    Exit;
  AIds.Clear;
  AKinds.Clear;
  AUris.Clear;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, kind, uri FROM knowledge_sources ORDER BY id',
    -1, @Stmt, nil), FDb, 'list sources');
  try
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      AIds.Add(ColumnText(Stmt, 0));
      AKinds.Add(ColumnText(Stmt, 1));
      AUris.Add(ColumnText(Stmt, 2));
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.DeleteSource(const ASourceId: string);
var
  Stmt: PSqlite3Stmt;
begin
  if Trim(ASourceId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'DELETE FROM knowledge_sources WHERE id=?1',
    -1, @Stmt, nil), FDb, 'delete source');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'delete source');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.HideSource(const ASourceId: string);
var
  Stmt: PSqlite3Stmt;
begin
  if Trim(ASourceId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE knowledge_sources SET enabled=0 WHERE id=?1',
    -1, @Stmt, nil), FDb, 'hide source disable');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'hide source disable');
  finally
    sqlite3_finalize(Stmt);
  end;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'DELETE FROM documents WHERE source_id=?1',
    -1, @Stmt, nil), FDb, 'hide source documents');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'hide source documents');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteKnowledgeStore.GetSourceConfig(const ASourceId: string;
  out AConfigJson: string): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  AConfigJson := '';
  if Trim(ASourceId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT config_json FROM knowledge_sources WHERE id=?1',
    -1, @Stmt, nil), FDb, 'get source config');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if sqlite3_step(Stmt) <> SQLITE_ROW then
      Exit;
    AConfigJson := ColumnText(Stmt, 0);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteKnowledgeStore.ListDocuments(const ASourceId: string;
  AIds, ATitles, ALocs: TStringList);
var
  Stmt: PSqlite3Stmt;
begin
  if (AIds = nil) or (ATitles = nil) or (ALocs = nil) then
    Exit;
  AIds.Clear;
  ATitles.Clear;
  ALocs.Clear;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, title, loc FROM documents WHERE source_id=?1 ORDER BY title',
    -1, @Stmt, nil), FDb, 'list documents');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      AIds.Add(ColumnText(Stmt, 0));
      ATitles.Add(ColumnText(Stmt, 1));
      ALocs.Add(ColumnText(Stmt, 2));
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteKnowledgeStore.FindDocument(const ADocumentId: string;
  out ATitle, ALoc: string): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  ATitle := '';
  ALoc := '';
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT title, loc FROM documents WHERE id=?1',
    -1, @Stmt, nil), FDb, 'find document');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ADocumentId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if sqlite3_step(Stmt) <> SQLITE_ROW then
      Exit;
    ATitle := ColumnText(Stmt, 0);
    ALoc := ColumnText(Stmt, 1);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteKnowledgeStore.GetJob(const AJobId: string; out AJob: TIngestJobRow): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  FillChar(AJob, SizeOf(AJob), 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, source_id, status, error_message, cancelled FROM ingest_jobs WHERE id=?1',
    -1, @Stmt, nil), FDb, 'get job');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AJobId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind');
    if sqlite3_step(Stmt) <> SQLITE_ROW then Exit;
    AJob.Id := ColumnText(Stmt, 0);
    AJob.SourceId := ColumnText(Stmt, 1);
    AJob.Status := ColumnText(Stmt, 2);
    AJob.ErrorMessage := ColumnText(Stmt, 3);
    AJob.Cancelled := sqlite3_column_int(Stmt, 4) <> 0;
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

end.