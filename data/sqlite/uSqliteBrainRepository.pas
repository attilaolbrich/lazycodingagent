unit uSqliteBrainRepository;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteBrainRepository = class(TInterfacedObject, IBrainMemoryRepository)
  private
    FDb: PSqlite3;
    FRequiredScope: string;
    function IsoTimestampNow: string;
    function ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
    function RowFromStmt(AStmt: PSqlite3Stmt): TBrainMemory;
    function ValidMemType(const S: string): Boolean;
    function ValidStatus(const S: string): Boolean;
    function NewMemoryId: string;
  public
    constructor Create(ADb: PSqlite3; const ARequiredScope: string);
    function Add(const AMemory: TBrainMemory; out AError: string): Boolean;
    procedure ListByStatus(const AStatus: string; out ARows: TBrainMemories);
    function SetStatus(const AId, AStatus: string; out AError: string): Boolean;
    function UpdateBody(const AId, ABody: string; out AError: string): Boolean;
    function Supersede(const AOldId, ANewId: string; out AError: string): Boolean;
    procedure Delete(const AId: string);
    function ContainsId(const AId: string): Boolean;
  end;

implementation

uses
  uSqliteCheck;

var
  GNextBrainMemNonce: QWord = 0;

constructor TSqliteBrainRepository.Create(ADb: PSqlite3; const ARequiredScope: string);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteBrainRepository requires an open database');
  FDb := ADb;
  FRequiredScope := Trim(ARequiredScope);
end;

function TSqliteBrainRepository.IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', Now);
end;

function TSqliteBrainRepository.ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
var
  P: PAnsiChar;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P <> nil then
    Result := string(P)
  else
    Result := '';
end;

function TSqliteBrainRepository.RowFromStmt(AStmt: PSqlite3Stmt): TBrainMemory;
begin
  Result.Id := ColumnText(AStmt, 0);
  Result.Scope := ColumnText(AStmt, 1);
  Result.MemType := ColumnText(AStmt, 2);
  Result.Body := ColumnText(AStmt, 3);
  Result.EvidenceTraceId := ColumnText(AStmt, 4);
  Result.Confidence := StrToFloatDef(ColumnText(AStmt, 5), 0);
  Result.Status := ColumnText(AStmt, 6);
  Result.SupersedesId := ColumnText(AStmt, 7);
  Result.CreatedAt := ColumnText(AStmt, 8);
  Result.UpdatedAt := ColumnText(AStmt, 9);
end;

function TSqliteBrainRepository.ValidMemType(const S: string): Boolean;
begin
  Result := (S = 'episodic') or (S = 'semantic') or (S = 'procedural');
end;

function TSqliteBrainRepository.ValidStatus(const S: string): Boolean;
begin
  Result := (S = 'candidate') or (S = 'approved') or (S = 'rejected') or
    (S = 'superseded');
end;

function TSqliteBrainRepository.NewMemoryId: string;
begin
  Inc(GNextBrainMemNonce);
  Result := 'mem_' + IntToStr(GetTickCount64) + '_' + IntToStr(GNextBrainMemNonce);
end;

function TSqliteBrainRepository.Add(const AMemory: TBrainMemory; out AError: string): Boolean;
var
  Mem: TBrainMemory;
  Stmt: PSqlite3Stmt;
  Ts: string;
begin
  Result := False;
  AError := '';
  Mem := AMemory;
  if Mem.Scope <> FRequiredScope then begin
    AError := 'wrong brain scope';
    Exit;
  end;
  if not ValidMemType(Trim(Mem.MemType)) then begin
    AError := 'invalid mem_type';
    Exit;
  end;
  if not ValidStatus(Trim(Mem.Status)) then begin
    AError := 'invalid status';
    Exit;
  end;
  if Trim(Mem.Body) = '' then begin
    AError := 'empty body';
    Exit;
  end;
  if Trim(Mem.Id) = '' then
    Mem.Id := NewMemoryId;
  Ts := IsoTimestampNow;
  if Trim(Mem.CreatedAt) = '' then
    Mem.CreatedAt := Ts;
  if Trim(Mem.UpdatedAt) = '' then
    Mem.UpdatedAt := Ts;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO brain_memories(id, scope, mem_type, body, evidence_trace_id, confidence, ' +
    'status, supersedes_id, created_at, updated_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)',
    -1, @Stmt, nil), FDb, 'brain insert');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Mem.Id)), -1,
      SQLITE_TRANSIENT), FDb, 'bind id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(Mem.Scope)), -1,
      SQLITE_TRANSIENT), FDb, 'bind scope');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(Mem.MemType)), -1,
      SQLITE_TRANSIENT), FDb, 'bind mem_type');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(Mem.Body)), -1,
      SQLITE_TRANSIENT), FDb, 'bind body');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(Mem.EvidenceTraceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind evidence');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(FloatToStr(Mem.Confidence))),
      -1, SQLITE_TRANSIENT), FDb, 'bind confidence');
    SqliteCheck(sqlite3_bind_text(Stmt, 7, PAnsiChar(AnsiString(Mem.Status)), -1,
      SQLITE_TRANSIENT), FDb, 'bind status');
    SqliteCheck(sqlite3_bind_text(Stmt, 8, PAnsiChar(AnsiString(Mem.SupersedesId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind supersedes');
    SqliteCheck(sqlite3_bind_text(Stmt, 9, PAnsiChar(AnsiString(Mem.CreatedAt)), -1,
      SQLITE_TRANSIENT), FDb, 'bind created');
    SqliteCheck(sqlite3_bind_text(Stmt, 10, PAnsiChar(AnsiString(Mem.UpdatedAt)), -1,
      SQLITE_TRANSIENT), FDb, 'bind updated');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'brain insert');
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteBrainRepository.ListByStatus(const AStatus: string;
  out ARows: TBrainMemories);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(ARows, 0);
  if Trim(AStatus) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, scope, mem_type, body, evidence_trace_id, confidence, status, ' +
    'supersedes_id, created_at, updated_at FROM brain_memories WHERE status=?1 ' +
    'ORDER BY updated_at, id',
    -1, @Stmt, nil), FDb, 'brain list');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Trim(AStatus))), -1,
      SQLITE_TRANSIENT), FDb, 'bind status');
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      SetLength(ARows, N + 1);
      ARows[N] := RowFromStmt(Stmt);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteBrainRepository.SetStatus(const AId, AStatus: string;
  out AError: string): Boolean;
var
  Stmt: PSqlite3Stmt;
  Ts: string;
begin
  Result := False;
  AError := '';
  if Trim(AId) = '' then begin
    AError := 'missing id';
    Exit;
  end;
  if not ValidStatus(Trim(AStatus)) then begin
    AError := 'invalid status';
    Exit;
  end;
  if not ContainsId(AId) then begin
    AError := 'memory not found';
    Exit;
  end;
  Ts := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE brain_memories SET status=?1, updated_at=?2 WHERE id=?3',
    -1, @Stmt, nil), FDb, 'brain set status');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Trim(AStatus))), -1,
      SQLITE_TRANSIENT), FDb, 'bind status');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
      FDb, 'bind updated');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind id');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'brain set status');
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteBrainRepository.UpdateBody(const AId, ABody: string;
  out AError: string): Boolean;
var
  Stmt: PSqlite3Stmt;
  Body, Ts: string;
begin
  Result := False;
  AError := '';
  if Trim(AId) = '' then begin
    AError := 'missing id';
    Exit;
  end;
  Body := Trim(ABody);
  if Body = '' then begin
    AError := 'empty body';
    Exit;
  end;
  if Length(Body) > 500 then
    SetLength(Body, 500);
  if not ContainsId(AId) then begin
    AError := 'memory not found';
    Exit;
  end;
  Ts := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE brain_memories SET body=?1, updated_at=?2 WHERE id=?3',
    -1, @Stmt, nil), FDb, 'brain update body');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Body)), -1, SQLITE_TRANSIENT),
      FDb, 'bind body');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
      FDb, 'bind updated');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind id');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'brain update body');
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteBrainRepository.Supersede(const AOldId, ANewId: string;
  out AError: string): Boolean;
var
  Err: PAnsiChar;
  Stmt: PSqlite3Stmt;
  Ts: string;
  Committed: Boolean;
begin
  Result := False;
  AError := '';
  Committed := False;
  if (Trim(AOldId) = '') or (Trim(ANewId) = '') then begin
    AError := 'missing id';
    Exit;
  end;
  if SameText(AOldId, ANewId) then begin
    AError := 'ids must differ';
    Exit;
  end;
  if not ContainsId(AOldId) then begin
    AError := 'old memory not found';
    Exit;
  end;
  if not ContainsId(ANewId) then begin
    AError := 'new memory not found';
    Exit;
  end;
  Err := nil;
  try
    SqliteCheck(sqlite3_exec(FDb, 'BEGIN IMMEDIATE;', nil, nil, @Err), FDb, 'brain supersede begin');
    if Err <> nil then sqlite3_free(Err);
    Err := nil;
    Ts := IsoTimestampNow;
    SqliteCheck(sqlite3_prepare_v2(FDb,
      'UPDATE brain_memories SET status=?1, updated_at=?2 WHERE id=?3',
      -1, @Stmt, nil), FDb, 'brain supersede old');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString('superseded')), -1,
        SQLITE_TRANSIENT), FDb, 'bind status');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
        FDb, 'bind updated');
      SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AOldId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind id');
      SqliteStepDone(sqlite3_step(Stmt), FDb, 'brain supersede old');
    finally
      sqlite3_finalize(Stmt);
    end;
    SqliteCheck(sqlite3_prepare_v2(FDb,
      'UPDATE brain_memories SET supersedes_id=?1, updated_at=?2 WHERE id=?3',
      -1, @Stmt, nil), FDb, 'brain supersede new');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AOldId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind supersedes');
      SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
        FDb, 'bind updated');
      SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(ANewId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind id');
      SqliteStepDone(sqlite3_step(Stmt), FDb, 'brain supersede new');
    finally
      sqlite3_finalize(Stmt);
    end;
    Err := nil;
    SqliteCheck(sqlite3_exec(FDb, 'COMMIT;', nil, nil, @Err), FDb, 'brain supersede commit');
    if Err <> nil then sqlite3_free(Err);
    Committed := True;
    Result := True;
  except
    on E: Exception do begin
      Err := nil;
      sqlite3_exec(FDb, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      AError := E.Message;
      Result := False;
    end;
  end;
  if (not Result) and (not Committed) then begin
    Err := nil;
    sqlite3_exec(FDb, 'ROLLBACK;', nil, nil, @Err);
    if Err <> nil then sqlite3_free(Err);
  end;
end;

procedure TSqliteBrainRepository.Delete(const AId: string);
var
  Stmt: PSqlite3Stmt;
begin
  if Trim(AId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb, 'DELETE FROM brain_memories WHERE id=?1', -1, @Stmt, nil),
    FDb, 'brain delete');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind id');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'brain delete');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteBrainRepository.ContainsId(const AId: string): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  if Trim(AId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb, 'SELECT 1 FROM brain_memories WHERE id=?1 LIMIT 1',
    -1, @Stmt, nil), FDb, 'brain contains');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind id');
    Result := sqlite3_step(Stmt) = SQLITE_ROW;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

end.