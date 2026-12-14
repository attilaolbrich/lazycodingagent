unit uSqliteExecutionTraceRepository;

{$mode ObjFPC}{$H+}

interface

uses
  uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteExecutionTraceRepository = class(TInterfacedObject, IExecutionTraceRepository)
  private
    FDb: PSqlite3;
    function IsoTimestampNow: string;
  public
    constructor Create(ADb: PSqlite3);
    function StartTrace(const ASessionId: string): string;
    procedure AppendEntry(const ATraceId: string; const AEntry: TTraceEntryRow);
    procedure LoadEntries(const ATraceId: string; out ARows: TTraceEntryRows);
    function FindTrace(const ATraceId: string; out ASessionId, ACreatedAt: string): Boolean;
    procedure DeleteTrace(const ATraceId: string);
    function LatestTraceId(const ASessionId: string): string;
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

constructor TSqliteExecutionTraceRepository.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteExecutionTraceRepository requires an open database');
  FDb := ADb;
end;

function TSqliteExecutionTraceRepository.IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now);
end;

function TSqliteExecutionTraceRepository.StartTrace(const ASessionId: string): string;
var
  Stmt: PSqlite3Stmt;
  Id, CreatedAt: string;
begin
  Id := 'trace_' + IntToHex(GetTickCount64, 16);
  CreatedAt := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO execution_traces(id, session_id, created_at) VALUES(?1,?2,?3)',
    -1, @Stmt, nil), FDb, 'prepare execution_traces insert');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Id)), -1, SQLITE_TRANSIENT), FDb,
      'bind trace id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind trace session');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(CreatedAt)), -1, SQLITE_TRANSIENT),
      FDb, 'bind trace created');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'execution_traces insert');
  finally
    sqlite3_finalize(Stmt);
  end;
  Result := Id;
end;

procedure TSqliteExecutionTraceRepository.AppendEntry(const ATraceId: string;
  const AEntry: TTraceEntryRow);
var
  Err: PAnsiChar;
  Seq: Integer;
  CreatedAt: string;
  MaxStmt, ExistsStmt, InsStmt: PSqlite3Stmt;
  SuccessInt: Integer;
begin
  if AEntry.CreatedAt <> '' then
    CreatedAt := AEntry.CreatedAt
  else
    CreatedAt := IsoTimestampNow;
  if AEntry.ToolSuccess then
    SuccessInt := 1
  else
    SuccessInt := 0;

  Err := nil;
  SqliteCheck(sqlite3_exec(FDb, 'BEGIN IMMEDIATE;', nil, nil, @Err), FDb, 'trace append begin');
  if Err <> nil then sqlite3_free(Err);
  try
    if AEntry.Seq <= 0 then
    begin
      SqliteCheck(sqlite3_prepare_v2(FDb,
        'SELECT COALESCE(MAX(seq), 0) + 1 FROM execution_trace_entries WHERE trace_id = ?1',
        -1, @MaxStmt, nil), FDb, 'prepare trace max seq');
      try
        SqliteCheck(sqlite3_bind_text(MaxStmt, 1, PAnsiChar(AnsiString(ATraceId)), -1,
          SQLITE_TRANSIENT), FDb, 'bind trace max id');
        if sqlite3_step(MaxStmt) <> SQLITE_ROW then
          raise Exception.Create('trace max seq');
        Seq := sqlite3_column_int(MaxStmt, 0);
      finally
        sqlite3_finalize(MaxStmt);
      end;
    end
    else
    begin
      Seq := AEntry.Seq;
      SqliteCheck(sqlite3_prepare_v2(FDb,
        'SELECT 1 FROM execution_trace_entries WHERE trace_id = ?1 AND seq = ?2',
        -1, @ExistsStmt, nil), FDb, 'prepare trace seq exists');
      try
        SqliteCheck(sqlite3_bind_text(ExistsStmt, 1, PAnsiChar(AnsiString(ATraceId)), -1,
          SQLITE_TRANSIENT), FDb, 'bind exists trace');
        SqliteCheck(sqlite3_bind_int(ExistsStmt, 2, Seq), FDb, 'bind exists seq');
        if sqlite3_step(ExistsStmt) = SQLITE_ROW then
          raise Exception.Create('trace seq already used');
      finally
        sqlite3_finalize(ExistsStmt);
      end;
    end;

    SqliteCheck(sqlite3_prepare_v2(FDb,
      'INSERT INTO execution_trace_entries(' +
      'trace_id, seq, kind, created_at, summary_text, payload_text, tool_name, tool_args_json, ' +
      'tool_output_json, tool_success, step, max_steps, agent_role_id, stage, plan_revision) ' +
      'VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)',
      -1, @InsStmt, nil), FDb, 'prepare trace entry insert');
    try
      SqliteCheck(sqlite3_bind_text(InsStmt, 1, PAnsiChar(AnsiString(ATraceId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry trace');
      SqliteCheck(sqlite3_bind_int(InsStmt, 2, Seq), FDb, 'bind entry seq');
      SqliteCheck(sqlite3_bind_text(InsStmt, 3, PAnsiChar(AnsiString(AEntry.Kind)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry kind');
      SqliteCheck(sqlite3_bind_text(InsStmt, 4, PAnsiChar(AnsiString(CreatedAt)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry created');
      SqliteCheck(sqlite3_bind_text(InsStmt, 5, PAnsiChar(AnsiString(AEntry.SummaryText)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry summary');
      SqliteCheck(sqlite3_bind_text(InsStmt, 6, PAnsiChar(AnsiString(AEntry.PayloadText)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry payload');
      SqliteCheck(sqlite3_bind_text(InsStmt, 7, PAnsiChar(AnsiString(AEntry.ToolName)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry tool name');
      SqliteCheck(sqlite3_bind_text(InsStmt, 8, PAnsiChar(AnsiString(AEntry.ToolArgsJson)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry tool args');
      SqliteCheck(sqlite3_bind_text(InsStmt, 9, PAnsiChar(AnsiString(AEntry.ToolOutputJson)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry tool output');
      SqliteCheck(sqlite3_bind_int(InsStmt, 10, SuccessInt), FDb, 'bind entry tool success');
      SqliteCheck(sqlite3_bind_int(InsStmt, 11, AEntry.Step), FDb, 'bind entry step');
      SqliteCheck(sqlite3_bind_int(InsStmt, 12, AEntry.MaxSteps), FDb, 'bind entry max_steps');
      SqliteCheck(sqlite3_bind_text(InsStmt, 13, PAnsiChar(AnsiString(AEntry.AgentRoleId)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry agent_role_id');
      SqliteCheck(sqlite3_bind_text(InsStmt, 14, PAnsiChar(AnsiString(AEntry.Stage)), -1,
        SQLITE_TRANSIENT), FDb, 'bind entry stage');
      SqliteCheck(sqlite3_bind_int(InsStmt, 15, AEntry.PlanRevision), FDb, 'bind entry plan_revision');
      SqliteStepDone(sqlite3_step(InsStmt), FDb, 'execution_trace_entries insert');
    finally
      sqlite3_finalize(InsStmt);
    end;

    Err := nil;
    SqliteCheck(sqlite3_exec(FDb, 'COMMIT;', nil, nil, @Err), FDb, 'trace append commit');
    if Err <> nil then sqlite3_free(Err);
  except
    Err := nil;
    sqlite3_exec(FDb, 'ROLLBACK;', nil, nil, @Err);
    if Err <> nil then sqlite3_free(Err);
    raise;
  end;
end;

procedure TSqliteExecutionTraceRepository.LoadEntries(const ATraceId: string;
  out ARows: TTraceEntryRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(ARows, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT seq, kind, created_at, summary_text, payload_text, tool_name, tool_args_json, ' +
    'tool_output_json, tool_success, step, max_steps, agent_role_id, stage, plan_revision ' +
    'FROM execution_trace_entries ' +
    'WHERE trace_id = ?1 ORDER BY seq',
    -1, @Stmt, nil), FDb, 'prepare trace entries load');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ATraceId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind load trace');
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do
    begin
      SetLength(ARows, N + 1);
      ARows[N].Seq := sqlite3_column_int(Stmt, 0);
      ARows[N].Kind := ColumnText(Stmt, 1);
      ARows[N].CreatedAt := ColumnText(Stmt, 2);
      ARows[N].SummaryText := ColumnText(Stmt, 3);
      ARows[N].PayloadText := ColumnText(Stmt, 4);
      ARows[N].ToolName := ColumnText(Stmt, 5);
      ARows[N].ToolArgsJson := ColumnText(Stmt, 6);
      ARows[N].ToolOutputJson := ColumnText(Stmt, 7);
      ARows[N].ToolSuccess := sqlite3_column_int(Stmt, 8) <> 0;
      ARows[N].Step := sqlite3_column_int(Stmt, 9);
      ARows[N].MaxSteps := sqlite3_column_int(Stmt, 10);
      ARows[N].AgentRoleId := ColumnText(Stmt, 11);
      ARows[N].Stage := ColumnText(Stmt, 12);
      ARows[N].PlanRevision := sqlite3_column_int(Stmt, 13);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteExecutionTraceRepository.FindTrace(const ATraceId: string; out ASessionId,
  ACreatedAt: string): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  ASessionId := '';
  ACreatedAt := '';
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT session_id, created_at FROM execution_traces WHERE id = ?1',
    -1, @Stmt, nil), FDb, 'prepare trace find');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ATraceId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind find trace');
    if sqlite3_step(Stmt) = SQLITE_ROW then
    begin
      Result := True;
      ASessionId := ColumnText(Stmt, 0);
      ACreatedAt := ColumnText(Stmt, 1);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteExecutionTraceRepository.LatestTraceId(const ASessionId: string): string;
var
  Stmt: PSqlite3Stmt;
begin
  Result := '';
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id FROM execution_traces WHERE session_id = ?1 ORDER BY created_at DESC LIMIT 1',
    -1, @Stmt, nil), FDb, 'prepare trace latest');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind latest session');
    if sqlite3_step(Stmt) = SQLITE_ROW then
      Result := ColumnText(Stmt, 0);
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteExecutionTraceRepository.DeleteTrace(const ATraceId: string);
var
  Stmt: PSqlite3Stmt;
begin
  SqliteCheck(sqlite3_prepare_v2(FDb, 'DELETE FROM execution_traces WHERE id = ?1', -1, @Stmt, nil),
    FDb, 'prepare trace delete');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ATraceId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind delete trace');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'execution_traces delete');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

end.