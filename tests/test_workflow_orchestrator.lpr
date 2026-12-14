program test_workflow_orchestrator;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uWorkflowOrchestrator,
  uWorkflowHandoff, uAgentRoles;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-orchestratortest-' +
    IntToStr(GetProcessID);
end;

type
  TStubPlanRepo = class(TInterfacedObject, IExecutionPlanRepository)
  public
    FTask: TExecutionTaskRow;
    MarkCompletedCount: Integer;
    constructor Create(const APlanId, ATaskId: string);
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

  TStubRoleRepo = class(TInterfacedObject, IAgentRoleRepository)
    procedure Upsert(const ARole: TAgentRoleRow);
    function Find(const AId: string; out ARole: TAgentRoleRow): Boolean;
    procedure ListRoles(out ARoles: TAgentRoleRows);
    function ToolAllowed(const ARoleId, AToolName: string): Boolean;
  end;

  TStubArtifactRepo = class(TInterfacedObject, IWorkflowArtifactRepository)
  private
    FItems: array of TWorkflowArtifact;
    FSeq: Integer;
  public
    function Add(const AItem: TWorkflowArtifact; out AError: string): Boolean;
    procedure ListForTask(const APlanId, ATaskId: string; out AItems: TWorkflowArtifactRows);
    function Latest(const APlanId, ATaskId, AStage: string; out AItem: TWorkflowArtifact): Boolean;
  end;

  TStubModel = class(TInterfacedObject, IWorkflowModel)
  public
    PlannerCalls: Integer;
    CoderCalls: Integer;
    ReviewerCalls: Integer;
    PlannerQueue: TStringList;
    CoderQueue: TStringList;
    ReviewerQueue: TStringList;
    constructor Create;
    destructor Destroy; override;
    function Complete(const ARoleId, AHandoff, AUserGoal: string): string;
  end;

  TStubTraceContext = class(TInterfacedObject, IWorkflowTraceContext)
  public
    LastRole: string;
    LastStage: string;
    LastRevision: Integer;
    procedure SetTraceContext(const ARoleId, AStage: string; ARevision: Integer);
  end;

  TStubRunner = class(TInterfacedObject, IRoleToolRunner)
  public
    Log: TStringList;
    constructor Create;
    destructor Destroy; override;
    function RunTool(const ARoleId, AToolName, AArgsJson: string; out AOutput: string): Boolean;
  end;

constructor TStubPlanRepo.Create(const APlanId, ATaskId: string);
begin
  inherited Create;
  MarkCompletedCount := 0;
  FillChar(FTask, SizeOf(FTask), 0);
  FTask.PlanId := APlanId;
  FTask.TaskId := ATaskId;
  FTask.DisplayOrder := 1;
  FTask.Title := 'ship';
  FTask.Status := 'pending';
  FTask.DependsOnJson := '[]';
  FTask.ApprovalStatus := 'none';
end;

procedure TStubPlanRepo.UpsertPlan(const AId, ATitle, AMarkdownDir: string);
begin
end;

procedure TStubPlanRepo.ListPlans(AIds, ATitles: TStringList);
begin
end;

procedure TStubPlanRepo.UpsertTask(const ATask: TExecutionTaskRow);
begin
  FTask := ATask;
end;

procedure TStubPlanRepo.ListTasks(const APlanId: string; out ATasks: TExecutionTaskRows);
begin
  SetLength(ATasks, 1);
  ATasks[0] := FTask;
end;

function TStubPlanRepo.MarkCompleted(const APlanId, ATaskId: string): Boolean;
begin
  Result := False;
  if not FTask.VerificationPassed then Exit;
  Inc(MarkCompletedCount);
  FTask.Status := 'completed';
  Result := True;
end;

procedure TStubPlanRepo.SetStatus(const APlanId, ATaskId, AStatus, ABlocker: string);
begin
  FTask.Status := AStatus;
  FTask.Blocker := ABlocker;
end;

procedure TStubPlanRepo.SetVerification(const APlanId, ATaskId: string; APassed: Boolean);
begin
  FTask.VerificationPassed := APassed;
end;

procedure TStubPlanRepo.SetApproval(const APlanId, ATaskId, AApproval: string);
begin
  FTask.ApprovalStatus := AApproval;
end;

procedure TStubPlanRepo.SetEvidence(const APlanId, ATaskId, ATraceId: string);
begin
end;

function TStubPlanRepo.NextEligibleTaskId(const APlanId: string): string;
begin
  Result := '';
end;

procedure TStubPlanRepo.ReconcileAfterRestart(const APlanId: string);
begin
end;

procedure TStubPlanRepo.DeletePlan(const APlanId: string);
begin
end;

function TStubPlanRepo.PlanRevision(const APlanId: string): Integer;
begin
  Result := 1;
end;

procedure TStubRoleRepo.Upsert(const ARole: TAgentRoleRow);
begin
end;

function TStubRoleRepo.Find(const AId: string; out ARole: TAgentRoleRow): Boolean;
begin
  FillChar(ARole, SizeOf(ARole), 0);
  if SameText(AId, ROLE_CODER) then begin
    ARole.Id := ROLE_CODER;
    ARole.MaxRetries := 3;
    Exit(True);
  end;
  Result := False;
end;

procedure TStubRoleRepo.ListRoles(out ARoles: TAgentRoleRows);
begin
  SetLength(ARoles, 0);
end;

function TStubRoleRepo.ToolAllowed(const ARoleId, AToolName: string): Boolean;
begin
  Result := False;
end;

function TStubArtifactRepo.Add(const AItem: TWorkflowArtifact; out AError: string): Boolean;
var
  Item: TWorkflowArtifact;
begin
  AError := '';
  Item := AItem;
  Inc(FSeq);
  if Item.Id = '' then
    Item.Id := 'art-' + IntToStr(FSeq);
  if Item.CreatedAt = '' then
    Item.CreatedAt := Format('2026-01-01T00:00:%.2dZ', [FSeq mod 60]);
  SetLength(FItems, Length(FItems) + 1);
  FItems[High(FItems)] := Item;
  Result := True;
end;

procedure TStubArtifactRepo.ListForTask(const APlanId, ATaskId: string;
  out AItems: TWorkflowArtifactRows);
var
  I, N: Integer;
begin
  N := 0;
  for I := 0 to High(FItems) do
    if (FItems[I].PlanId = APlanId) and (FItems[I].TaskId = ATaskId) then
      Inc(N);
  SetLength(AItems, N);
  N := 0;
  for I := 0 to High(FItems) do
    if (FItems[I].PlanId = APlanId) and (FItems[I].TaskId = ATaskId) then begin
      AItems[N] := FItems[I];
      Inc(N);
    end;
end;

function TStubArtifactRepo.Latest(const APlanId, ATaskId, AStage: string;
  out AItem: TWorkflowArtifact): Boolean;
var
  Items: TWorkflowArtifactRows;
  I: Integer;
begin
  Result := False;
  FillChar(AItem, SizeOf(AItem), 0);
  ListForTask(APlanId, ATaskId, Items);
  for I := High(Items) downto 0 do
    if Items[I].Stage = AStage then begin
      AItem := Items[I];
      Exit(True);
    end;
end;

procedure TStubTraceContext.SetTraceContext(const ARoleId, AStage: string;
  ARevision: Integer);
begin
  LastRole := ARoleId;
  LastStage := AStage;
  LastRevision := ARevision;
end;

constructor TStubModel.Create;
begin
  inherited Create;
  PlannerQueue := TStringList.Create;
  CoderQueue := TStringList.Create;
  ReviewerQueue := TStringList.Create;
end;

destructor TStubModel.Destroy;
begin
  PlannerQueue.Free;
  CoderQueue.Free;
  ReviewerQueue.Free;
  inherited Destroy;
end;

function TStubModel.Complete(const ARoleId, AHandoff, AUserGoal: string): string;
begin
  if SameText(ARoleId, ROLE_PLANNER) then begin
    Inc(PlannerCalls);
  if PlannerQueue.Count > 0 then begin
      Result := PlannerQueue[0];
      PlannerQueue.Delete(0);
      Exit;
    end;
    Result := 'plan text';
    Exit;
  end;
  if SameText(ARoleId, ROLE_CODER) then begin
    Inc(CoderCalls);
    if CoderQueue.Count > 0 then begin
      Result := CoderQueue[0];
      CoderQueue.Delete(0);
      Exit;
    end;
    Result := 'implemented';
    Exit;
  end;
  if SameText(ARoleId, ROLE_REVIEWER) then begin
    Inc(ReviewerCalls);
    if ReviewerQueue.Count > 0 then begin
      Result := ReviewerQueue[0];
      ReviewerQueue.Delete(0);
      Exit;
    end;
    Result := 'VERDICT: accept';
    Exit;
  end;
  Result := '';
end;

constructor TStubRunner.Create;
begin
  inherited Create;
  Log := TStringList.Create;
end;

destructor TStubRunner.Destroy;
begin
  Log.Free;
  inherited Destroy;
end;

function TStubRunner.RunTool(const ARoleId, AToolName, AArgsJson: string;
  out AOutput: string): Boolean;
begin
  Log.Add(Trim(ARoleId) + ' ' + Trim(AToolName));
  AOutput := 'ok';
  Result := SameText(ARoleId, ROLE_CODER);
end;

function MakeOrchestrator(APlans: IExecutionPlanRepository; ARoles: IAgentRoleRepository;
  AArtifacts: IWorkflowArtifactRepository; AModel: IWorkflowModel;
  ARunner: IRoleToolRunner): TWorkflowOrchestrator;
begin
  Result := TWorkflowOrchestrator.Create(APlans, ARoles, AArtifacts, AModel, ARunner);
end;

procedure TestTraceContextOnPlanStage;
var
  Plans: IExecutionPlanRepository;
  Roles: IAgentRoleRepository;
  Artifacts: IWorkflowArtifactRepository;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
  StubModel: TStubModel;
  StubTrace: TStubTraceContext;
  Orch: TWorkflowOrchestrator;
begin
  Plans := TStubPlanRepo.Create('p', 't');
  Roles := TStubRoleRepo.Create;
  Artifacts := TStubArtifactRepo.Create;
  StubModel := TStubModel.Create;
  Model := StubModel;
  Runner := TStubRunner.Create;
  StubTrace := TStubTraceContext.Create;
  Orch := MakeOrchestrator(Plans, Roles, Artifacts, Model, Runner);
  try
    Orch.SetTraceContextTarget(StubTrace);
    Orch.Start('p', 't', 'ship');
    Orch.RunNext;
    if StubTrace.LastRole <> ROLE_PLANNER then
      Fail('Expected planner role on trace context');
    if StubTrace.LastStage <> 'plan' then
      Fail('Expected plan stage on trace context');
    if StubModel.CoderCalls <> 0 then
      Fail('Coder must not run before approval');
  finally
    Orch.Free;
  end;
end;

procedure TestCoderDoesNotRunBeforeApproval;
var
  Plans: IExecutionPlanRepository;
  Roles: IAgentRoleRepository;
  Artifacts: IWorkflowArtifactRepository;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
  StubModel: TStubModel;
  Orch: TWorkflowOrchestrator;
  Status: string;
begin
  Plans := TStubPlanRepo.Create('p', 't');
  Roles := TStubRoleRepo.Create;
  Artifacts := TStubArtifactRepo.Create;
  StubModel := TStubModel.Create;
  Model := StubModel;
  Runner := TStubRunner.Create;
  Orch := MakeOrchestrator(Plans, Roles, Artifacts, Model, Runner);
  try
    Orch.Start('p', 't', 'ship');
    Status := Orch.RunNext;
    if Status <> 'planned' then
      Fail('Expected planned, got ' + Status);
    if StubModel.PlannerCalls <> 1 then
      Fail('Planner should run once');
    if StubModel.CoderCalls <> 0 then
      Fail('Coder should not run before approval');
    Status := Orch.RunNext;
    if Status <> 'awaiting approval' then
      Fail('Expected awaiting approval, got ' + Status);
    if StubModel.CoderCalls <> 0 then
      Fail('Coder still 0 on second RunNext');
    if StubModel.PlannerCalls <> 1 then
      Fail('Planner should not run again');
    Orch.ApprovePlan('p', 't');
    Status := Orch.RunNext;
    if StubModel.CoderCalls <> 1 then
      Fail('Coder should run once after approval');
  finally
    Orch.Free;
  end;
end;

procedure TestReviewerWriteIsNotExecuted;
var
  Plans: IExecutionPlanRepository;
  Roles: IAgentRoleRepository;
  Artifacts: IWorkflowArtifactRepository;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
  StubModel: TStubModel;
  StubPlan: TStubPlanRepo;
  StubRunner: TStubRunner;
  Orch: TWorkflowOrchestrator;
  Reason: string;
begin
  StubPlan := TStubPlanRepo.Create('p', 't');
  Plans := StubPlan;
  Roles := TStubRoleRepo.Create;
  Artifacts := TStubArtifactRepo.Create;
  StubModel := TStubModel.Create;
  StubModel.PlannerQueue.Add('plan');
  StubModel.CoderQueue.Add('done');
  StubModel.ReviewerQueue.Add('CALL write_file' + LineEnding + 'VERDICT: accept');
  Model := StubModel;
  StubRunner := TStubRunner.Create;
  Runner := StubRunner;
  Orch := MakeOrchestrator(Plans, Roles, Artifacts, Model, Runner);
  try
    Orch.Start('p', 't', 'ship');
    Orch.RunNext;
    Orch.ApprovePlan('p', 't');
    Orch.RunNext;
    Orch.RunNext;
    if StubRunner.Log.IndexOf('role-reviewer write_file') >= 0 then
      Fail('Reviewer write must not run');
    if StubPlan.MarkCompletedCount <> 1 then
      Fail('MarkCompleted expected 1');
    if not StubPlan.FTask.VerificationPassed then
      Fail('Verification should be true');
    if TryAuthorizeTool('', 'role-reviewer', 'write_file', Reason) then
      Fail('Empty workspace should deny reviewer write');
  finally
    Orch.Free;
  end;
end;

procedure TestFourthRepairDoesNotRun;
var
  Plans: IExecutionPlanRepository;
  Roles: IAgentRoleRepository;
  Artifacts: IWorkflowArtifactRepository;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
  StubModel: TStubModel;
  StubPlan: TStubPlanRepo;
  Orch: TWorkflowOrchestrator;
  Status: string;
begin
  StubPlan := TStubPlanRepo.Create('p', 't');
  Plans := StubPlan;
  Roles := TStubRoleRepo.Create;
  Artifacts := TStubArtifactRepo.Create;
  StubModel := TStubModel.Create;
  StubModel.PlannerQueue.Add('plan');
  StubModel.CoderQueue.Add('implemented');
  StubModel.CoderQueue.Add('implemented');
  StubModel.CoderQueue.Add('implemented');
  StubModel.CoderQueue.Add('implemented');
  StubModel.ReviewerQueue.Add('VERDICT: changes');
  StubModel.ReviewerQueue.Add('VERDICT: changes');
  StubModel.ReviewerQueue.Add('VERDICT: changes');
  StubModel.ReviewerQueue.Add('VERDICT: changes');
  Model := StubModel;
  Runner := TStubRunner.Create;
  Orch := MakeOrchestrator(Plans, Roles, Artifacts, Model, Runner);
  try
    Orch.Start('p', 't', 'ship');
    Orch.RunNext;
    Orch.ApprovePlan('p', 't');
    while StubModel.CoderCalls < 4 do
      Orch.RunNext;
    if StubModel.CoderCalls <> 4 then
      Fail(Format('Expected coder count 4, got %d', [StubModel.CoderCalls]));
    Status := Orch.RunNext;
    if Status <> 'blocked' then
      Fail('Expected blocked after repair limit, got ' + Status);
    if StubPlan.FTask.Blocker <> 'Repair limit reached' then
      Fail('Blocker text mismatch');
    if StubModel.CoderCalls <> 4 then
      Fail('Coder must not run on limit review');
    Orch.RunNext;
    if StubModel.CoderCalls <> 4 then
      Fail('Coder count should stay 4');
  finally
    Orch.Free;
  end;
end;

procedure TestCompleteOnlyOnAccept;
var
  Plans: IExecutionPlanRepository;
  Roles: IAgentRoleRepository;
  Artifacts: IWorkflowArtifactRepository;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
  StubModel: TStubModel;
  StubPlan: TStubPlanRepo;
  Orch: TWorkflowOrchestrator;
begin
  StubPlan := TStubPlanRepo.Create('p', 't');
  Plans := StubPlan;
  Roles := TStubRoleRepo.Create;
  Artifacts := TStubArtifactRepo.Create;
  StubModel := TStubModel.Create;
  StubModel.PlannerQueue.Add('plan');
  StubModel.CoderQueue.Add('implemented');
  StubModel.ReviewerQueue.Add('VERDICT: changes');
  Model := StubModel;
  Runner := TStubRunner.Create;
  Orch := MakeOrchestrator(Plans, Roles, Artifacts, Model, Runner);
  try
    Orch.Start('p', 't', 'ship');
    Orch.RunNext;
    Orch.ApprovePlan('p', 't');
    Orch.RunNext;
    Orch.RunNext;
    if StubPlan.MarkCompletedCount <> 0 then
      Fail('MarkCompleted should stay 0 on changes verdict');
  finally
    Orch.Free;
  end;
end;

procedure TestApprovePlanPersists;
var
  Plans: IExecutionPlanRepository;
  Artifacts: IWorkflowArtifactRepository;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
  StubModel: TStubModel;
  Orch: TWorkflowOrchestrator;
  Task: TExecutionTaskRow;
  Tasks: TExecutionTaskRows;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace('test-ws-orch');
  try
    Plans := TAppDatabase.ExecutionPlans('test-ws-orch');
    Plans.UpsertPlan('plan-1', 'Demo', '.plan/execution/plan-1');
    FillChar(Task, SizeOf(Task), 0);
    Task.PlanId := 'plan-1';
    Task.TaskId := 'task-1';
    Task.DisplayOrder := 1;
    Task.Title := 'Task';
    Task.Status := 'pending';
    Task.DependsOnJson := '[]';
    Task.ApprovalStatus := 'none';
    Plans.UpsertTask(Task);
    Artifacts := TAppDatabase.WorkflowArtifacts('test-ws-orch');
    StubModel := TStubModel.Create;
    Model := StubModel;
    Runner := TStubRunner.Create;
    Orch := TWorkflowOrchestrator.Create(Plans, TAppDatabase.AgentRoles('test-ws-orch'),
      Artifacts, Model, Runner);
    try
      Orch.ApprovePlan('plan-1', 'task-1');
      Plans.ListTasks('plan-1', Tasks);
      if Length(Tasks) <> 1 then
        Fail('Expected one task');
      if Tasks[0].ApprovalStatus <> 'approved' then
        Fail('Approval should persist');
      if StubModel.CoderCalls <> 0 then
        Fail('Approve must not call coder');
    finally
      Orch.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace('test-ws-orch');
  end;
end;

begin
  TestTraceContextOnPlanStage;
  TestCoderDoesNotRunBeforeApproval;
  TestReviewerWriteIsNotExecuted;
  TestFourthRepairDoesNotRun;
  TestCompleteOnlyOnAccept;
  TestApprovePlanPersists;
  WriteLn('Workflow orchestrator tests passed.');
end.