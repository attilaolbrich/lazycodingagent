unit uSqliteExecutionPlanRepository;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteExecutionPlanRepository = class(TInterfacedObject, IExecutionPlanRepository)
  private
    FDb: PSqlite3;
    function IsoTimestampNow: string;
    function LoadTaskRow(const APlanId, ATaskId: string; out ARow: TExecutionTaskRow): Boolean;
    function DependsSatisfied(const ATasks: TExecutionTaskRows; const ATask: TExecutionTaskRow): Boolean;
  public
    constructor Create(ADb: PSqlite3);
    procedure UpsertPlan(const AId, ATitle, AMarkdownDir: string);
    procedure ListPlans(AIds, ATitles: TStringList);
    procedure UpsertTask(const ATask: TExecutionTaskRow);
    procedure ListTasks(const APlanId: string; out ATasks: TExecutionTaskRows);
    function MarkCompleted(const APlanId, ATaskId: string): Boolean;
    procedure SetStatus(const APlanId, ATaskId, AStatus, ABlocker: string);
    procedure SetVerification(const APlanId, ATaskId: string; APassed: Boolean);
    procedure SetApproval(const APlanId, ATaskId, AApproval: string);
    procedure SetEvidence(const APlanId, ATaskId, ATraceId: string);
    function NextEligibleTaskId(const APlanId: string): string;
    procedure ReconcileAfterRestart(const APlanId: string);
    procedure DeletePlan(const APlanId: string);
    function PlanRevision(const APlanId: string): Integer;
  end;

implementation

uses
  SysUtils, fpjson, jsonparser, uSqliteCheck, uExecutionPlanPath;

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

constructor TSqliteExecutionPlanRepository.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteExecutionPlanRepository requires an open database');
  FDb := ADb;
end;

function TSqliteExecutionPlanRepository.IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now);
end;

function TSqliteExecutionPlanRepository.LoadTaskRow(const APlanId, ATaskId: string;
  out ARow: TExecutionTaskRow): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  FillChar(ARow, SizeOf(ARow), 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT plan_id, task_id, display_order, title, status, depends_on_json, ' +
    'approval_status, evidence_trace_id, verification_passed, blocker ' +
    'FROM execution_tasks WHERE plan_id=?1 AND task_id=?2',
    -1, @Stmt, nil), FDb, 'prepare load task');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind task');
    if sqlite3_step(Stmt) <> SQLITE_ROW then
      Exit;
    ARow.PlanId := ColumnText(Stmt, 0);
    ARow.TaskId := ColumnText(Stmt, 1);
    ARow.DisplayOrder := sqlite3_column_int(Stmt, 2);
    ARow.Title := ColumnText(Stmt, 3);
    ARow.Status := ColumnText(Stmt, 4);
    ARow.DependsOnJson := ColumnText(Stmt, 5);
    ARow.ApprovalStatus := ColumnText(Stmt, 6);
    ARow.EvidenceTraceId := ColumnText(Stmt, 7);
    ARow.VerificationPassed := sqlite3_column_int(Stmt, 8) <> 0;
    ARow.Blocker := ColumnText(Stmt, 9);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.UpsertPlan(const AId, ATitle, AMarkdownDir: string);
var
  Stmt: PSqlite3Stmt;
  Ts: string;
begin
  ValidateExecutionPlanMarkdownDir(AMarkdownDir);
  Ts := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO execution_plans(id, title, markdown_dir, revision, updated_at) ' +
    'VALUES(?1,?2,?3,1,?4) ON CONFLICT(id) DO UPDATE SET title=excluded.title, ' +
    'markdown_dir=excluded.markdown_dir, revision=revision+1, updated_at=excluded.updated_at',
    -1, @Stmt, nil), FDb, 'prepare upsert plan');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1, SQLITE_TRANSIENT), FDb,
      'bind plan id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATitle)), -1, SQLITE_TRANSIENT),
      FDb, 'bind title');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AMarkdownDir)), -1,
      SQLITE_TRANSIENT), FDb, 'bind md dir');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
      FDb, 'bind updated');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'upsert plan');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.ListPlans(AIds, ATitles: TStringList);
var
  Stmt: PSqlite3Stmt;
begin
  if AIds <> nil then
    AIds.Clear;
  if ATitles <> nil then
    ATitles.Clear;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, title FROM execution_plans ORDER BY updated_at DESC',
    -1, @Stmt, nil), FDb, 'prepare list plans');
  try
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      if AIds <> nil then
        AIds.Add(ColumnText(Stmt, 0));
      if ATitles <> nil then
        ATitles.Add(ColumnText(Stmt, 1));
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.UpsertTask(const ATask: TExecutionTaskRow);
var
  Stmt: PSqlite3Stmt;
  Dep, Evidence, Blocker: string;
  VerInt: Integer;
begin
  Dep := ATask.DependsOnJson;
  if Dep = '' then Dep := '[]';
  Evidence := ATask.EvidenceTraceId;
  Blocker := ATask.Blocker;
  if ATask.VerificationPassed then VerInt := 1 else VerInt := 0;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO execution_tasks(plan_id, task_id, display_order, title, status, ' +
    'depends_on_json, approval_status, evidence_trace_id, verification_passed, blocker) ' +
    'VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10) ON CONFLICT(plan_id, task_id) DO UPDATE SET ' +
    'display_order=excluded.display_order, title=excluded.title, status=excluded.status, ' +
    'depends_on_json=excluded.depends_on_json, approval_status=excluded.approval_status, ' +
    'evidence_trace_id=excluded.evidence_trace_id, verification_passed=excluded.verification_passed, ' +
    'blocker=excluded.blocker',
    -1, @Stmt, nil), FDb, 'prepare upsert task');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ATask.PlanId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATask.TaskId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind task');
    SqliteCheck(sqlite3_bind_int(Stmt, 3, ATask.DisplayOrder), FDb, 'bind order');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(ATask.Title)), -1,
      SQLITE_TRANSIENT), FDb, 'bind title');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(ATask.Status)), -1,
      SQLITE_TRANSIENT), FDb, 'bind status');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(Dep)), -1, SQLITE_TRANSIENT),
      FDb, 'bind depends');
    SqliteCheck(sqlite3_bind_text(Stmt, 7, PAnsiChar(AnsiString(ATask.ApprovalStatus)), -1,
      SQLITE_TRANSIENT), FDb, 'bind approval');
    SqliteCheck(sqlite3_bind_text(Stmt, 8, PAnsiChar(AnsiString(Evidence)), -1,
      SQLITE_TRANSIENT), FDb, 'bind evidence');
    SqliteCheck(sqlite3_bind_int(Stmt, 9, VerInt), FDb, 'bind verification');
    SqliteCheck(sqlite3_bind_text(Stmt, 10, PAnsiChar(AnsiString(Blocker)), -1,
      SQLITE_TRANSIENT), FDb, 'bind blocker');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'upsert task');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.ListTasks(const APlanId: string;
  out ATasks: TExecutionTaskRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(ATasks, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT plan_id, task_id, display_order, title, status, depends_on_json, ' +
    'approval_status, evidence_trace_id, verification_passed, blocker FROM execution_tasks ' +
    'WHERE plan_id=?1 ORDER BY display_order, task_id',
    -1, @Stmt, nil), FDb, 'prepare list tasks');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind plan');
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      SetLength(ATasks, N + 1);
      ATasks[N].PlanId := ColumnText(Stmt, 0);
      ATasks[N].TaskId := ColumnText(Stmt, 1);
      ATasks[N].DisplayOrder := sqlite3_column_int(Stmt, 2);
      ATasks[N].Title := ColumnText(Stmt, 3);
      ATasks[N].Status := ColumnText(Stmt, 4);
      ATasks[N].DependsOnJson := ColumnText(Stmt, 5);
      ATasks[N].ApprovalStatus := ColumnText(Stmt, 6);
      ATasks[N].EvidenceTraceId := ColumnText(Stmt, 7);
      ATasks[N].VerificationPassed := sqlite3_column_int(Stmt, 8) <> 0;
      ATasks[N].Blocker := ColumnText(Stmt, 9);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteExecutionPlanRepository.MarkCompleted(const APlanId, ATaskId: string): Boolean;
var
  Row: TExecutionTaskRow;
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  if not LoadTaskRow(APlanId, ATaskId, Row) then Exit;
  if not Row.VerificationPassed then Exit;
  if not ((Row.ApprovalStatus = 'none') or (Row.ApprovalStatus = 'approved')) then Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE execution_tasks SET status=''completed'' WHERE plan_id=?1 AND task_id=?2',
    -1, @Stmt, nil), FDb, 'prepare mark completed');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind task');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'mark completed');
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.SetStatus(const APlanId, ATaskId, AStatus,
  ABlocker: string);
var
  Row: TExecutionTaskRow;
  Stmt: PSqlite3Stmt;
  BlockerVal: string;
begin
  if not ((AStatus = 'pending') or (AStatus = 'running') or (AStatus = 'blocked') or
          (AStatus = 'awaiting_review') or (AStatus = 'failed')) then
    Exit;
  if not LoadTaskRow(APlanId, ATaskId, Row) then Exit;
  if (Row.Status = 'running') and (AStatus = 'running') then
    Exit;
  BlockerVal := ABlocker;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE execution_tasks SET status=?3, blocker=?4 WHERE plan_id=?1 AND task_id=?2',
    -1, @Stmt, nil), FDb, 'prepare set status');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind task');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AStatus)), -1, SQLITE_TRANSIENT),
      FDb, 'bind status');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(BlockerVal)), -1,
      SQLITE_TRANSIENT), FDb, 'bind blocker');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'set status');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.SetVerification(const APlanId, ATaskId: string;
  APassed: Boolean);
var
  Stmt: PSqlite3Stmt;
  V: Integer;
begin
  if APassed then V := 1 else V := 0;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE execution_tasks SET verification_passed=?3 WHERE plan_id=?1 AND task_id=?2',
    -1, @Stmt, nil), FDb, 'prepare set verification');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind task');
    SqliteCheck(sqlite3_bind_int(Stmt, 3, V), FDb, 'bind ver');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'set verification');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.SetApproval(const APlanId, ATaskId,
  AApproval: string);
var
  Stmt: PSqlite3Stmt;
begin
  if not ((AApproval = 'none') or (AApproval = 'pending') or (AApproval = 'approved')) then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE execution_tasks SET approval_status=?3 WHERE plan_id=?1 AND task_id=?2',
    -1, @Stmt, nil), FDb, 'prepare set approval');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind task');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(AApproval)), -1, SQLITE_TRANSIENT),
      FDb, 'bind approval');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'set approval');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.SetEvidence(const APlanId, ATaskId, ATraceId: string);
var
  Stmt: PSqlite3Stmt;
begin
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE execution_tasks SET evidence_trace_id=?3 WHERE plan_id=?1 AND task_id=?2',
    -1, @Stmt, nil), FDb, 'prepare set evidence');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ATaskId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind task');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(ATraceId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind evidence');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'set evidence');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionPlanRepository.ReconcileAfterRestart(const APlanId: string);
var
  Stmt: PSqlite3Stmt;
const
  BLOCKER_MSG = 'Interrupted by restart. Not re-run automatically.';
begin
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'UPDATE execution_tasks SET status=''blocked'', blocker=?2 WHERE plan_id=?1 AND status=''running''',
    -1, @Stmt, nil), FDb, 'prepare reconcile');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(BLOCKER_MSG)), -1,
      SQLITE_TRANSIENT), FDb, 'bind blocker');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'reconcile');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TaskStatusById(const ATasks: TExecutionTaskRows; const AId: string): string;
var
  I: Integer;
begin
  for I := 0 to High(ATasks) do
    if ATasks[I].TaskId = AId then
      Exit(ATasks[I].Status);
  Result := '';
end;

function TSqliteExecutionPlanRepository.DependsSatisfied(const ATasks: TExecutionTaskRows;
  const ATask: TExecutionTaskRow): Boolean;
var
  Data: TJSONData;
  Arr: TJSONArray;
  I: Integer;
  DepId: string;
begin
  Result := False;
  Data := nil;
  try
    try
      Data := GetJSON(ATask.DependsOnJson);
    except
      Exit;
    end;
    if Data = nil then Exit;
    if not (Data is TJSONArray) then
      Exit;
    Arr := TJSONArray(Data);
    for I := 0 to Arr.Count - 1 do begin
      if not (Arr.Items[I] is TJSONString) then
        Exit;
      DepId := TJSONString(Arr.Items[I]).AsString;
      if TaskStatusById(ATasks, DepId) <> 'completed' then
        Exit;
    end;
    Result := True;
  finally
    if Data <> nil then
      Data.Free;
  end;
end;

function TSqliteExecutionPlanRepository.NextEligibleTaskId(const APlanId: string): string;
var
  Tasks: TExecutionTaskRows;
  I: Integer;
begin
  Result := '';
  ListTasks(APlanId, Tasks);
  for I := 0 to High(Tasks) do begin
    if Tasks[I].Status <> 'pending' then Continue;
    if Tasks[I].ApprovalStatus = 'pending' then Continue;
    if not DependsSatisfied(Tasks, Tasks[I]) then Continue;
    Exit(Tasks[I].TaskId);
  end;
end;

procedure TSqliteExecutionPlanRepository.DeletePlan(const APlanId: string);
var
  Stmt: PSqlite3Stmt;
begin
  if Trim(APlanId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'DELETE FROM execution_plans WHERE id=?1',
    -1, @Stmt, nil), FDb, 'delete plan');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind plan id');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'delete plan');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteExecutionPlanRepository.PlanRevision(const APlanId: string): Integer;
var
  Stmt: PSqlite3Stmt;
begin
  Result := 0;
  if Trim(APlanId) = '' then
    Exit;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT revision FROM execution_plans WHERE id=?1',
    -1, @Stmt, nil), FDb, 'prepare plan revision');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(APlanId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind plan id');
    if sqlite3_step(Stmt) <> SQLITE_ROW then
      Exit;
    Result := sqlite3_column_int(Stmt, 0);
  finally
    sqlite3_finalize(Stmt);
  end;
end;

end.