unit uSqliteKnowledgeSchemaProbe;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

procedure ProbeInsertSample(const ADbPath: string);
function ProbeFtsCount(const ADbPath, AMatch: string): Integer;
procedure ProbeUpdateChunkText(const ADbPath, AChunkId, AText: string);
procedure ProbeDeleteChunk(const ADbPath, AChunkId: string);
procedure ProbeDeleteSource(const ADbPath, ASourceId: string);
function ProbeCountRows(const ADbPath, ATable: string): Integer;
procedure ProbeInsertEmbedding(const ADbPath, AChunkId, AModelId: string;
  ADim, ANormalized: Integer; const ABlob: array of Byte);
function ProbeEmbeddingExists(const ADbPath, AChunkId: string): Boolean;

implementation

uses
  uSqlite3Embed, uSqliteCheck;

procedure OpenProbeDb(const ADbPath: string; out ADb: PSqlite3);
var
  PathUtf8: UTF8String;
  Err: PAnsiChar;
begin
  ADb := nil;
  PathUtf8 := UTF8Encode(ADbPath);
  SqliteCheck(sqlite3_open_v2(PAnsiChar(PathUtf8), @ADb,
    SQLITE_OPEN_READWRITE, nil), ADb, 'probe sqlite3_open');
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb, 'PRAGMA foreign_keys=ON;', nil, nil, @Err), ADb,
    'probe foreign_keys');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb, 'PRAGMA busy_timeout=5000;', nil, nil, @Err), ADb,
    'probe busy_timeout');
  if Err <> nil then sqlite3_free(Err);
end;

function IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now);
end;

procedure ProbeInsertSample(const ADbPath: string);
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
  Ts: string;
begin
  Ts := IsoTimestampNow;
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'INSERT INTO knowledge_sources(id, kind, uri, config_json, enabled, updated_at) ' +
      'VALUES(?1,?2,?3,?4,?5,?6)',
      -1, @Stmt, nil), Db, 'probe insert source');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, 'src1', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, 'local', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 3, 'file://sample', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 4, '{}', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_int(Stmt, 5, 1), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
        Db, 'bind');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe insert source');
    finally
      sqlite3_finalize(Stmt);
    end;

    SqliteCheck(sqlite3_prepare_v2(Db,
      'INSERT INTO documents(id, source_id, title, loc, content_hash, fetched_at) ' +
      'VALUES(?1,?2,?3,?4,?5,?6)',
      -1, @Stmt, nil), Db, 'probe insert document');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, 'doc1', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, 'src1', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 3, 'Doc', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 4, 'loc', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 5, 'h1', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
        Db, 'bind');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe insert document');
    finally
      sqlite3_finalize(Stmt);
    end;

    SqliteCheck(sqlite3_prepare_v2(Db,
      'INSERT INTO chunks(id, document_id, chunk_index, text, loc_detail, content_hash) ' +
      'VALUES(?1,?2,?3,?4,?5,?6)',
      -1, @Stmt, nil), Db, 'probe insert chunk');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, 'chk1', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, 'doc1', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_int(Stmt, 3, 0), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 4, 'alpha', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 5, '', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 6, 'h2', -1, SQLITE_TRANSIENT), Db, 'bind');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe insert chunk');
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

function ProbeFtsCount(const ADbPath, AMatch: string): Integer;
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
  MatchUtf8: UTF8String;
begin
  Result := 0;
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'SELECT text FROM chunks_fts WHERE chunks_fts MATCH ?1',
      -1, @Stmt, nil), Db, 'probe fts');
    try
      MatchUtf8 := UTF8Encode(AMatch);
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(MatchUtf8), -1, SQLITE_TRANSIENT),
        Db, 'bind match');
      while sqlite3_step(Stmt) = SQLITE_ROW do
        Inc(Result);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

procedure ProbeUpdateChunkText(const ADbPath, AChunkId, AText: string);
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
begin
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'UPDATE chunks SET text=?2 WHERE id=?1',
      -1, @Stmt, nil), Db, 'probe update chunk');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
        SQLITE_TRANSIENT), Db, 'bind id');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AText)), -1,
        SQLITE_TRANSIENT), Db, 'bind text');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe update chunk');
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

procedure ProbeDeleteChunk(const ADbPath, AChunkId: string);
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
begin
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'DELETE FROM chunks WHERE id=?1',
      -1, @Stmt, nil), Db, 'probe delete chunk');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
        SQLITE_TRANSIENT), Db, 'bind id');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe delete chunk');
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

procedure ProbeDeleteSource(const ADbPath, ASourceId: string);
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
begin
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'DELETE FROM knowledge_sources WHERE id=?1',
      -1, @Stmt, nil), Db, 'probe delete source');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASourceId)), -1,
        SQLITE_TRANSIENT), Db, 'bind id');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe delete source');
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

procedure ProbeInsertEmbedding(const ADbPath, AChunkId, AModelId: string;
  ADim, ANormalized: Integer; const ABlob: array of Byte);
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
begin
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'INSERT INTO chunk_embeddings(chunk_id, model_id, dim, normalized, embedding_blob) ' +
      'VALUES(?1,?2,?3,?4,?5)',
      -1, @Stmt, nil), Db, 'probe insert embedding');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
        SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AModelId)), -1,
        SQLITE_TRANSIENT), Db, 'bind');
      SqliteCheck(sqlite3_bind_int(Stmt, 3, ADim), Db, 'bind');
      SqliteCheck(sqlite3_bind_int(Stmt, 4, ANormalized), Db, 'bind');
      if Length(ABlob) > 0 then
        SqliteCheck(sqlite3_bind_blob(Stmt, 5, @ABlob[0], Length(ABlob), SQLITE_TRANSIENT),
          Db, 'bind blob')
      else
        SqliteCheck(sqlite3_bind_blob(Stmt, 5, nil, 0, SQLITE_TRANSIENT), Db, 'bind blob');
      SqliteStepDone(sqlite3_step(Stmt), Db, 'probe insert embedding');
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

function ProbeEmbeddingExists(const ADbPath, AChunkId: string): Boolean;
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db,
      'SELECT 1 FROM chunk_embeddings WHERE chunk_id=?1 LIMIT 1',
      -1, @Stmt, nil), Db, 'probe embedding exists');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AChunkId)), -1,
        SQLITE_TRANSIENT), Db, 'bind');
      Result := sqlite3_step(Stmt) = SQLITE_ROW;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

function ProbeCountRows(const ADbPath, ATable: string): Integer;
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
  Sql: PAnsiChar;
begin
  if ATable = 'documents' then
    Sql := 'SELECT COUNT(*) FROM documents'
  else if ATable = 'chunks' then
    Sql := 'SELECT COUNT(*) FROM chunks'
  else
    raise Exception.Create('ProbeCountRows: invalid table');
  OpenProbeDb(ADbPath, Db);
  try
    SqliteCheck(sqlite3_prepare_v2(Db, Sql, -1, @Stmt, nil), Db, 'probe count');
    try
      if sqlite3_step(Stmt) <> SQLITE_ROW then
        raise Exception.Create('ProbeCountRows: no count row');
      Result := sqlite3_column_int(Stmt, 0);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    sqlite3_close(Db);
  end;
end;

end.