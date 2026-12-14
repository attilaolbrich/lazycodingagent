program test_trace_replay;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}{$IFDEF UseCThreads}
  cthreads,
  {$ENDIF}{$ENDIF}
  Interfaces,
  SysUtils, uAppDatabase, uRepositoryInterfaces, uAgentExecutionLog, uTraceReplay;

type
  TRaisingTraceRepo = class(TInterfacedObject, IExecutionTraceRepository)
  public
    function StartTrace(const ASessionId: string): string;
    procedure AppendEntry(const ATraceId: string; const AEntry: TTraceEntryRow);
    procedure LoadEntries(const ATraceId: string; out ARows: TTraceEntryRows);
    function FindTrace(const ATraceId: string; out ASessionId, ACreatedAt: string): Boolean;
    procedure DeleteTrace(const ATraceId: string);
    function LatestTraceId(const ASessionId: string): string;
  end;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-replaytest-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function TRaisingTraceRepo.StartTrace(const ASessionId: string): string;
begin
  Result := 'x';
end;

procedure TRaisingTraceRepo.AppendEntry(const ATraceId: string; const AEntry: TTraceEntryRow);
begin
  raise Exception.Create('boom');
end;

procedure TRaisingTraceRepo.LoadEntries(const ATraceId: string; out ARows: TTraceEntryRows);
begin
  SetLength(ARows, 0);
end;

function TRaisingTraceRepo.FindTrace(const ATraceId: string; out ASessionId,
  ACreatedAt: string): Boolean;
begin
  Result := False;
end;

procedure TRaisingTraceRepo.DeleteTrace(const ATraceId: string);
begin
end;

function TRaisingTraceRepo.LatestTraceId(const ASessionId: string): string;
begin
  Result := '';
end;

procedure TestSqliteRoundTrip;
const
  WsId = 'test-ws-replay';
var
  Repo: IExecutionTraceRepository;
  TraceId: string;
  Row: TTraceEntryRow;
  Log: TAgentExecutionLog;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    TraceId := Repo.StartTrace('sess-replay');
    FillChar(Row, SizeOf(Row), 0);
    Row.Seq := 0;
    Row.Kind := 'tool';
    Row.ToolName := 'Shell';
    Row.ToolOutputJson := 'ran-tool';
    Row.PayloadText := 'ran-tool';
    Row.ToolSuccess := True;
    Repo.AppendEntry(TraceId, Row);
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    Log := TAgentExecutionLog.Create;
    try
      if not LoadTraceForDisplay(Repo, TraceId, Log) then
        Fail('LoadTraceForDisplay should succeed');
      if Log.Count <> 1 then
        Fail('Expected 1 entry after replay');
      if Log.Entry(0).Kind <> elToolExecution then
        Fail('Wrong entry kind');
      if Log.Entry(0).ToolName <> 'Shell' then
        Fail('Wrong tool name');
      if Log.Entry(0).ToolOutputJson <> 'ran-tool' then
        Fail('Wrong tool output');
      if LoadTraceForDisplay(Repo, 'missing', Log) then
        Fail('missing trace should fail');
    finally
      Log.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;
end;

procedure TestSaveSafely;
var
  BadRepo: IExecutionTraceRepository;
  Log: TAgentExecutionLog;
  Err: string;
  Ok: Boolean;
begin
  BadRepo := TRaisingTraceRepo.Create;
  Log := TAgentExecutionLog.Create;
  try
    Log.AddTool('Shell', '{}', 'ran-tool', '', True, 1, 2);
    Ok := SaveTraceEntrySafely(BadRepo, 'trace_x', Log.Entry(0), Err);
    if Ok then
      Fail('SaveTraceEntrySafely should return false');
    if Pos('boom', Err) = 0 then
      Fail('Expected boom in error message');
  finally
    Log.Free;
  end;
end;

procedure TestTraceWorkflowFields;
const
  WsId = 'test-ws-trace-ctx';
var
  Repo: IExecutionTraceRepository;
  TraceId: string;
  Row: TTraceEntryRow;
  Rows: TTraceEntryRows;
  Log: TAgentExecutionLog;
  Md: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    TraceId := Repo.StartTrace('sess-ctx');
    FillChar(Row, SizeOf(Row), 0);
    Row.Kind := 'assistant';
    Row.PayloadText := 'review ok';
    Row.AgentRoleId := 'role-reviewer';
    Row.Stage := 'review';
    Row.PlanRevision := 2;
    Repo.AppendEntry(TraceId, Row);
    FillChar(Row, SizeOf(Row), 0);
    Row.Kind := 'user_prompt';
    Row.PayloadText := 'plain';
    Repo.AppendEntry(TraceId, Row);
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    Repo.LoadEntries(TraceId, Rows);
    if Length(Rows) <> 2 then
      Fail('Expected 2 entries');
    if Rows[0].AgentRoleId <> 'role-reviewer' then
      Fail('reviewer role mismatch');
    if Rows[0].Stage <> 'review' then
      Fail('review stage mismatch');
    if Rows[0].PlanRevision <> 2 then
      Fail('revision mismatch');
    if Rows[1].AgentRoleId <> '' then
      Fail('default role should be empty');
    if Rows[1].Stage <> '' then
      Fail('default stage should be empty');
    if Rows[1].PlanRevision <> 0 then
      Fail('default revision should be 0');
    Log := TAgentExecutionLog.Create;
    try
      if not LoadTraceForDisplay(Repo, TraceId, Log) then
        Fail('LoadTraceForDisplay failed');
      Md := Log.Entry(0).BuildInspectorMarkdown;
      if Pos('role-reviewer', Md) = 0 then
        Fail('inspector missing role');
      if Pos('review', Md) = 0 then
        Fail('inspector missing stage');
    finally
      Log.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;
end;

begin
  TestSqliteRoundTrip;
  TestTraceWorkflowFields;
  TestSaveSafely;
  WriteLn('Trace replay tests passed.');
end.