unit uSqliteWorkflowArtifactRepository;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteWorkflowArtifactRepository = class(TInterfacedObject, IWorkflowArtifactRepository)
  private
    FDb: PSqlite3;
    function IsoTimestampNow: string;
    function ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
    function RowFromStmt(AStmt: PSqlite3Stmt): TWorkflowArtifact;
    function ValidateStage(const AStage: string): Boolean;
  public
    constructor Create(ADb: PSqlite3);
    function Add(const AItem: TWorkflowArtifact; out AError: string): Boolean;
    procedure ListForTask(const APlanId, ATaskId: string; out AItems: TWorkflowArtifactRows);
    function Latest(const APlanId, ATaskId, AStage: string; out AItem: TWorkflowArtifact): Boolean;
  end;

implementation

uses
  uSqliteCheck;

const
  MAX_BODY_LEN = 32000;

var
  GNextArtifactNonce: QWord = 0;

constructor TSqliteWorkflowArtifactRepository.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteWorkflowArtifactRepository requires an open database');
  FDb := ADb;
end;

function TSqliteWorkflowArtifactRepository.IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now);
end;

function TSqliteWorkflowArtifactRepository.ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
var
  P: PAnsiChar;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P <> nil then
    Result := string(P)
  else
    Result := '';
end;

function TSqliteWorkflowArtifactRepository.RowFromStmt(AStmt: PSqlite3Stmt): TWorkflowArtifact;
begin
  Result.Id := ColumnText(AStmt, 0);
  Result.PlanId := ColumnText(AStmt, 1);
  Result.TaskId := ColumnText(AStmt, 2);
  Result.Stage := ColumnText(AStmt, 3);
  Result.Body := ColumnText(AStmt, 4);
  Result.TraceId := ColumnText(AStmt, 5);
  Result.CreatedAt := ColumnText(AStmt, 6);
end;

function TSqliteWorkflowArtifactRepository.ValidateStage(const AStage: string): Boolean;
begin
  Result := (AStage = 'plan') or (AStage = 'implementation') or (AStage = 'review');
end;

function TSqliteWorkflowArtifactRepository.Add(const AItem: TWorkflowArtifact;
  out AError: string): Boolean;
var
  Item: TWorkflowArtifact;
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  AError := '';
  Item := AItem;
  if (Trim(Item.PlanId) = '') or (Trim(Item.TaskId) = '') or (Trim(Item.Stage) = '') then begin
    AError := 'Artifact requires plan, task, and stage';
    Exit;
  end;
  if not ValidateStage(Item.Stage) then begin
    AError := 'Unsupported artifact stage';
    Exit;
  end;
  if Length(Item.Body) > MAX_BODY_LEN then begin
    AError := 'Artifact body exceeds 32000 characters';
    Exit;
  end;
  if Trim(Item.Id) = '' then begin
    Inc(GNextArtifactNonce);
    Item.Id := 'art_' + IntToHex(GetTickCount64, 12) + IntToHex(GNextArtifactNonce, 8);
  end;
  if Trim(Item.CreatedAt) = '' then
    Item.CreatedAt := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO workflow_artifacts(id, plan_id, task_id, stage, body, trace_id, created_at) ' +
    'VALUES (?1,?2,?3,?4,?5,?6,?7)',
    -1, @Stmt, nil), FDb, 'insert workflow artifact');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Item.Id)), -1,
      SQLITE_TRANSIENT), FDb, 'bind id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(Item.PlanId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(Item.TaskId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind task');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(Item.Stage)), -1,
      SQLITE_TRANSIENT), FDb, 'bind stage');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(Item.Body)), -1,
      SQLITE_TRANSIENT), FDb, 'bind body');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Item.TraceId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind trace');
    SqliteCheck(sqlite3_bind_text(Stmt, 7, PAnsiChar(AnsiString(Item.CreatedAt)), -1,
      SQLITE_TRANSIENT), FDb, 'bind created');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'insert workflow artifact');
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteWorkflowArtifactRepository.ListForTask(const APlanId, ATaskId: string;
  out AItems: TWorkflowArtifactRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(AItems, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, plan_id, task_id, stage, body, trace_id, created_at FROM workflow_artifacts ' +
    'WHERE plan_id=?1 AND task_id=?2 ORDER BY created_at, id',
    -1, @Stmt, nil), FDb, 'list workflow artifacts');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind task');
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      SetLength(AItems, N + 1);
      AItems[N] := RowFromStmt(Stmt);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteWorkflowArtifactRepository.Latest(const APlanId, ATaskId, AStage: string;
  out AItem: TWorkflowArtifact): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  FillChar(AItem, SizeOf(AItem), 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, plan_id, task_id, stage, body, trace_id, created_at FROM workflow_artifacts ' +
    'WHERE plan_id=?1 AND task_id=?2 AND stage=?3 ORDER BY created_at DESC LIMIT 1',
    -1, @Stmt, nil), FDb, 'latest workflow artifact');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind task');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AStage)), -1,
      SQLITE_TRANSIENT), FDb, 'bind stage');
    if sqlite3_step(Stmt) <> SQLITE_ROW then
      Exit;
    AItem := RowFromStmt(Stmt);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

end.