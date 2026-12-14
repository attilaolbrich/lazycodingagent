program test_execution_plans;

{$mode objfpc}{$H+}

uses
  SysUtils, StrUtils, Classes, uAppDatabase, uRepositoryInterfaces,
  uExecutionPlanMarkdown, uExecutionPlanResume;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-plantest-' +
    IntToStr(GetProcessID);
end;

function TempWorkspaceRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-planws-' +
    IntToStr(GetProcessID);
  ForceDirectories(Result);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

procedure FillTask(var R: TExecutionTaskRow; const APlanId, ATaskId: string;
  AOrder: Integer; const ATitle, AStatus, ADepends: string);
begin
  FillChar(R, SizeOf(R), 0);
  R.PlanId := APlanId;
  R.TaskId := ATaskId;
  R.DisplayOrder := AOrder;
  R.Title := ATitle;
  R.Status := AStatus;
  R.DependsOnJson := ADepends;
  R.ApprovalStatus := 'none';
end;

function TaskStatus(Repo: IExecutionPlanRepository; const APlanId, ATaskId: string): string;
var
  Tasks: TExecutionTaskRows;
  I: Integer;
begin
  Repo.ListTasks(APlanId, Tasks);
  for I := 0 to High(Tasks) do
    if Tasks[I].TaskId = ATaskId then
      Exit(Tasks[I].Status);
  Fail('Task not found: ' + ATaskId);
end;

function TaskBlocker(Repo: IExecutionPlanRepository; const APlanId, ATaskId: string): string;
var
  Tasks: TExecutionTaskRows;
  I: Integer;
begin
  Repo.ListTasks(APlanId, Tasks);
  for I := 0 to High(Tasks) do
    if Tasks[I].TaskId = ATaskId then
      Exit(Tasks[I].Blocker);
  Fail('Task not found: ' + ATaskId);
end;

procedure TestExecutionPlanFlow;
const
  WsId = 'test-ws-plans';
  PlanId = 'plan1';
  MdDir = '.plan/execution/plan1';
var
  Repo: IExecutionPlanRepository;
  Task: TExecutionTaskRow;
  Tasks: TExecutionTaskRows;
  WsRoot, ProgressPath, EscPath, Content, Line: string;
  SL: TStringList;
  BadThrown: Boolean;
  I: Integer;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionPlans(WsId);
    Repo.UpsertPlan(PlanId, 'Test plan', MdDir);

    FillTask(Task, PlanId, '001', 1, 'First', 'pending', '[]');
    Repo.UpsertTask(Task);
    FillTask(Task, PlanId, '002', 2, 'Second', 'pending', '["001"]');
    Repo.UpsertTask(Task);

    if Repo.NextEligibleTaskId(PlanId) <> '001' then
      Fail('Next eligible should be 001');

    if Repo.MarkCompleted(PlanId, '001') then
      Fail('MarkCompleted should fail without verification');
    if TaskStatus(Repo, PlanId, '001') <> 'pending' then
      Fail('001 should stay pending');

    Repo.SetVerification(PlanId, '001', True);
    if not Repo.MarkCompleted(PlanId, '001') then
      Fail('MarkCompleted should succeed after verification');
    if Repo.NextEligibleTaskId(PlanId) <> '002' then
      Fail('Next eligible should be 002');

    Repo.SetApproval(PlanId, '002', 'pending');
    if Repo.NextEligibleTaskId(PlanId) <> '' then
      Fail('Next eligible should be empty when approval pending');

    FillTask(Task, PlanId, '003', 3, 'Third', 'running', '[]');
    Repo.UpsertTask(Task);
    Repo.ReconcileAfterRestart(PlanId);
    if TaskStatus(Repo, PlanId, '003') <> 'blocked' then
      Fail('003 should be blocked after reconcile');
    if Pos('Not re-run', TaskBlocker(Repo, PlanId, '003')) = 0 then
      Fail('003 blocker should mention Not re-run');
    if TaskStatus(Repo, PlanId, '001') <> 'completed' then
      Fail('001 should stay completed');
    if TaskStatus(Repo, PlanId, '003') = 'pending' then
      Fail('003 should not be pending');

    Repo.SetStatus(PlanId, '002', 'completed', '');
    if TaskStatus(Repo, PlanId, '002') <> 'pending' then
      Fail('SetStatus completed should be ignored');

    BadThrown := False;
    try
      Repo.UpsertPlan(PlanId, 't', '/tmp/x');
    except
      BadThrown := True;
    end;
    if not BadThrown then
      Fail('UpsertPlan /tmp/x should raise');
    BadThrown := False;
    try
      Repo.UpsertPlan(PlanId, 't', '.plan/execution/../../etc');
    except
      BadThrown := True;
    end;
    if not BadThrown then
      Fail('UpsertPlan traversal should raise');
    EscPath := IncludeTrailingPathDelimiter(WsRoot) + 'etc' + PathDelim + 'progress.md';
    if FileExists(EscPath) then
      Fail('progress.md should not exist at escape path after UpsertPlan');

    BadThrown := False;
    try
      WriteExecutionPlanProgress(WsRoot, '.plan/execution/../../etc', []);
    except
      BadThrown := True;
    end;
    if not BadThrown then
      Fail('WriteExecutionPlanProgress traversal should raise');
    if FileExists(EscPath) then
      Fail('progress.md should not exist at escape path after writer');

    Repo.ListTasks(PlanId, Tasks);
    WriteExecutionPlanProgress(WsRoot, MdDir, Tasks);
    ProgressPath := IncludeTrailingPathDelimiter(WsRoot) +
      StringReplace(MdDir, '/', PathDelim, [rfReplaceAll]) + PathDelim + 'progress.md';
    if not FileExists(ProgressPath) then
      Fail('progress.md missing at ' + ProgressPath);
    SL := TStringList.Create;
    try
      SL.LoadFromFile(ProgressPath);
      Content := SL.Text;
      for I := 0 to SL.Count - 1 do begin
        Line := SL[I];
        if Pos('001', Line) > 0 then begin
          if Pos('[x]', Line) = 0 then
            Fail('001 line should contain [x]');
        end;
        if Pos('002', Line) > 0 then begin
          if Pos('[ ]', Line) = 0 then
            Fail('002 line should contain [ ]');
          if Pos('[x]', Line) > 0 then
            Fail('002 line should not contain [x]');
        end;
        if Pos('003', Line) > 0 then begin
          if Pos('[ ]', Line) = 0 then
            Fail('003 line should contain [ ]');
          if Pos('[x]', Line) > 0 then
            Fail('003 line should not contain [x]');
        end;
      end;
      if Content = '' then
        Fail('progress.md empty');
    finally
      SL.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;
end;

procedure TestListPlansOrder;
const
  WsId = 'test-ws-plans-list';
var
  Repo: IExecutionPlanRepository;
  Ids, Titles: TStringList;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionPlans(WsId);
    Repo.UpsertPlan('planA', 'Older', '.plan/execution/planA');
    Sleep(1100);
    Repo.UpsertPlan('planB', 'Newer', '.plan/execution/planB');
    Ids := TStringList.Create;
    Titles := TStringList.Create;
    try
      Repo.ListPlans(Ids, Titles);
      if Ids.Count <> 2 then
        Fail('Expected 2 plans, got ' + IntToStr(Ids.Count));
      if (Ids[0] <> 'planB') or (Titles[0] <> 'Newer') then
        Fail('First plan should be planB/Newer');
      if (Ids[1] <> 'planA') or (Titles[1] <> 'Older') then
        Fail('Second plan should be planA/Older');
    finally
      Titles.Free;
      Ids.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;
end;

function CountPhrase(const AText, APhrase: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P > 0 do begin
    P := PosEx(APhrase, AText, P);
    if P > 0 then begin
      Inc(Result);
      P := P + Length(APhrase);
    end;
  end;
end;

procedure TestReconcileExecutionPlans;
const
  WsId = 'test-ws-resume';
  PlanId = 'planR';
var
  Repo: IExecutionPlanRepository;
  Task: TExecutionTaskRow;
  WsRoot, Err, Blocker, SrcPath, Src: string;
  SL: TStringList;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionPlans(WsId);
    Repo.UpsertPlan(PlanId, 'Resume', '.plan/execution/planR');

    FillChar(Task, SizeOf(Task), 0);
    Task.PlanId := PlanId;
    Task.TaskId := '001';
    Task.DisplayOrder := 1;
    Task.Title := 'Done';
    Task.Status := 'completed';
    Task.DependsOnJson := '[]';
    Task.ApprovalStatus := 'none';
    Task.VerificationPassed := True;
    Repo.UpsertTask(Task);

    FillTask(Task, PlanId, '002', 2, 'Running', 'running', '["001"]');
    Repo.UpsertTask(Task);
    FillTask(Task, PlanId, '003', 3, 'Waiting', 'pending', '["001"]');
    Repo.UpsertTask(Task);

    ReconcileExecutionPlans(WsId, WsRoot, Err);
    if Err <> '' then
      Fail('Unexpected markdown error: ' + Err);
    if TaskStatus(Repo, PlanId, '001') <> 'completed' then
      Fail('001 should stay completed');
    if TaskStatus(Repo, PlanId, '002') <> 'blocked' then
      Fail('002 should be blocked');
    Blocker := TaskBlocker(Repo, PlanId, '002');
    if CountPhrase(Blocker, 'Not re-run') <> 1 then
      Fail('002 blocker should contain Not re-run once');
    if TaskStatus(Repo, PlanId, '003') <> 'pending' then
      Fail('003 should stay pending');

    ReconcileExecutionPlans(WsId, WsRoot, Err);
    if TaskStatus(Repo, PlanId, '001') <> 'completed' then
      Fail('001 should stay completed after second reconcile');
    if TaskStatus(Repo, PlanId, '003') <> 'pending' then
      Fail('003 should stay pending after second reconcile');
    Blocker := TaskBlocker(Repo, PlanId, '002');
    if CountPhrase(Blocker, 'Not re-run') <> 1 then
      Fail('002 blocker should not duplicate Not re-run');
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;

  SrcPath := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../uExecutionPlanResume.pas');
  if not FileExists(SrcPath) then
    Fail('Missing unit source: ' + SrcPath);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(SrcPath);
    Src := SL.Text;
    if Pos('uAgentTools', Src) > 0 then
      Fail('uExecutionPlanResume must not use uAgentTools');
    if Pos('uLlmClient', Src) > 0 then
      Fail('uExecutionPlanResume must not use uLlmClient');
  finally
    SL.Free;
  end;
end;

begin
  TestExecutionPlanFlow;
  TestListPlansOrder;
  TestReconcileExecutionPlans;
  WriteLn('Execution plan tests passed.');
end.