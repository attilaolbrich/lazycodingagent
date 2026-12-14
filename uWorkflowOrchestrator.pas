unit uWorkflowOrchestrator;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uRepositoryInterfaces, uWorkflowHandoff;

const
  ROLE_PLANNER = 'role-planner';
  ROLE_CODER = 'role-coder';
  ROLE_REVIEWER = 'role-reviewer';

type
  TWorkflowStage = (
    wsPlan, wsAwaitApproval, wsImplement, wsRepair, wsReview, wsDone, wsStopped);

  IWorkflowModel = interface
    ['{A0D345F7-9261-44EE-B3A8-C4F607B589DA}']
    function Complete(const ARoleId, AHandoff, AUserGoal: string): string;
  end;

  IRoleToolRunner = interface
    ['{B1E456A8-0372-45FF-C4B9-D50718C69AEB}']
    function RunTool(const ARoleId, AToolName, AArgsJson: string; out AOutput: string): Boolean;
  end;

  IWorkflowTraceContext = interface
    ['{C2F567B9-1483-46AA-95C0-E61829D70BFC}']
    procedure SetTraceContext(const ARoleId, AStage: string; ARevision: Integer);
  end;

  TWorkflowOrchestrator = class
  private
    FPlans: IExecutionPlanRepository;
    FRoles: IAgentRoleRepository;
    FArtifacts: IWorkflowArtifactRepository;
    FModel: IWorkflowModel;
    FTools: IRoleToolRunner;
    FPlanId: string;
    FTaskId: string;
    FUserGoal: string;
    FTraceContext: IWorkflowTraceContext;
    procedure ApplyTraceContext(const ARoleId, AStage: string);
    function GetTaskRow(out ATask: TExecutionTaskRow): Boolean;
    procedure LoadArtifacts(out AItems: TWorkflowArtifactRows);
    function ImplementationCount(const AItems: TWorkflowArtifactRows): Integer;
    function HasPlanArtifact(const AItems: TWorkflowArtifactRows): Boolean;
    function LatestArtifact(const AItems: TWorkflowArtifactRows): TWorkflowArtifact;
    function LatestReviewBody(const AItems: TWorkflowArtifactRows): string;
    function VerdictAccept(const ABody: string): Boolean;
    function VerdictChanges(const ABody: string): Boolean;
    function MaxRepairRetries: Integer;
    function ResolveStage: TWorkflowStage;
    function HandoffText: string;
    procedure ApplyReviewVerdict(const AReviewBody: string; out AStatus: string);
  public
    constructor Create(APlans: IExecutionPlanRepository; ARoles: IAgentRoleRepository;
      AArtifacts: IWorkflowArtifactRepository; AModel: IWorkflowModel;
      ATools: IRoleToolRunner);
    procedure Start(const APlanId, ATaskId, AUserGoal: string);
    procedure ApprovePlan(const APlanId, ATaskId: string);
    procedure SetTraceContextTarget(ATarget: IWorkflowTraceContext);
    function RunNext: string;
    function RepairCount: Integer;
  end;

implementation

function TrimLine(const S: string): string;
begin
  Result := Trim(S);
end;

function TWorkflowOrchestrator.GetTaskRow(out ATask: TExecutionTaskRow): Boolean;
var
  Tasks: TExecutionTaskRows;
  I: Integer;
begin
  Result := False;
  FillChar(ATask, SizeOf(ATask), 0);
  if (FPlanId = '') or (FTaskId = '') then
    Exit;
  FPlans.ListTasks(FPlanId, Tasks);
  for I := 0 to High(Tasks) do
    if Tasks[I].TaskId = FTaskId then begin
      ATask := Tasks[I];
      Exit(True);
    end;
end;

procedure TWorkflowOrchestrator.LoadArtifacts(out AItems: TWorkflowArtifactRows);
begin
  if (FPlanId = '') or (FTaskId = '') then
    SetLength(AItems, 0)
  else
    FArtifacts.ListForTask(FPlanId, FTaskId, AItems);
end;

function TWorkflowOrchestrator.ImplementationCount(const AItems: TWorkflowArtifactRows): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(AItems) do
    if AItems[I].Stage = 'implementation' then
      Inc(Result);
end;

function TWorkflowOrchestrator.HasPlanArtifact(const AItems: TWorkflowArtifactRows): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(AItems) do
    if AItems[I].Stage = 'plan' then
      Exit(True);
  Result := False;
end;

function TWorkflowOrchestrator.LatestArtifact(const AItems: TWorkflowArtifactRows): TWorkflowArtifact;
begin
  FillChar(Result, SizeOf(Result), 0);
  if Length(AItems) > 0 then
    Result := AItems[High(AItems)];
end;

function TWorkflowOrchestrator.LatestReviewBody(const AItems: TWorkflowArtifactRows): string;
var
  I: Integer;
begin
  Result := '';
  for I := High(AItems) downto 0 do
    if AItems[I].Stage = 'review' then
      Exit(AItems[I].Body);
end;

function TWorkflowOrchestrator.VerdictAccept(const ABody: string): Boolean;
var
  SL: TStringList;
  I: Integer;
  L: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Text := ABody;
    for I := 0 to SL.Count - 1 do begin
      L := TrimLine(SL[I]);
      if L = 'VERDICT: accept' then
        Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

function TWorkflowOrchestrator.VerdictChanges(const ABody: string): Boolean;
var
  SL: TStringList;
  I: Integer;
  L: string;
  HasAccept: Boolean;
begin
  HasAccept := VerdictAccept(ABody);
  if HasAccept then
    Exit(False);
  SL := TStringList.Create;
  try
    SL.Text := ABody;
    for I := 0 to SL.Count - 1 do begin
      L := TrimLine(SL[I]);
      if L = 'VERDICT: changes' then
        Exit(True);
    end;
    Result := True;
  finally
    SL.Free;
  end;
end;

function TWorkflowOrchestrator.MaxRepairRetries: Integer;
var
  Role: TAgentRoleRow;
begin
  Result := 3;
  if Assigned(FRoles) and FRoles.Find(ROLE_CODER, Role) and (Role.MaxRetries >= 1) then
    Result := Role.MaxRetries;
end;

function TWorkflowOrchestrator.RepairCount: Integer;
var
  Items: TWorkflowArtifactRows;
  N: Integer;
begin
  LoadArtifacts(Items);
  N := ImplementationCount(Items);
  if N <= 0 then
    Result := 0
  else
    Result := N - 1;
end;

function TWorkflowOrchestrator.ResolveStage: TWorkflowStage;
var
  Task: TExecutionTaskRow;
  Items: TWorkflowArtifactRows;
  Last: TWorkflowArtifact;
  ImplN: Integer;
begin
  if not GetTaskRow(Task) then
    Exit(wsStopped);
  if Task.Status = 'completed' then
    Exit(wsDone);
  if Task.Status = 'blocked' then
    Exit(wsStopped);
  LoadArtifacts(Items);
  if VerdictAccept(LatestReviewBody(Items)) then
    Exit(wsDone);
  if not HasPlanArtifact(Items) then
    Exit(wsPlan);
  if Task.ApprovalStatus <> 'approved' then
    Exit(wsAwaitApproval);
  Last := LatestArtifact(Items);
  if Last.Stage = 'implementation' then
    Exit(wsReview);
  if (Last.Stage = 'plan') or (Last.Stage = 'review') then begin
    ImplN := ImplementationCount(Items);
    if ImplN = 0 then
      Exit(wsImplement)
    else
      Exit(wsRepair);
  end;
  Exit(wsStopped);
end;

function TWorkflowOrchestrator.HandoffText: string;
var
  Items: TWorkflowArtifactRows;
begin
  LoadArtifacts(Items);
  Result := BuildHandoff(Items);
end;

constructor TWorkflowOrchestrator.Create(APlans: IExecutionPlanRepository;
  ARoles: IAgentRoleRepository; AArtifacts: IWorkflowArtifactRepository;
  AModel: IWorkflowModel; ATools: IRoleToolRunner);
begin
  inherited Create;
  FPlans := APlans;
  FRoles := ARoles;
  FArtifacts := AArtifacts;
  FModel := AModel;
  FTools := ATools;
  FPlanId := '';
  FTaskId := '';
  FUserGoal := '';
end;

procedure TWorkflowOrchestrator.Start(const APlanId, ATaskId, AUserGoal: string);
begin
  FPlanId := APlanId;
  FTaskId := ATaskId;
  FUserGoal := AUserGoal;
end;

procedure TWorkflowOrchestrator.SetTraceContextTarget(ATarget: IWorkflowTraceContext);
begin
  FTraceContext := ATarget;
end;

procedure TWorkflowOrchestrator.ApplyTraceContext(const ARoleId, AStage: string);
var
  Rev: Integer;
begin
  if FTraceContext = nil then
    Exit;
  Rev := 0;
  if Assigned(FPlans) and (FPlanId <> '') then
    Rev := FPlans.PlanRevision(FPlanId);
  FTraceContext.SetTraceContext(ARoleId, AStage, Rev);
end;

procedure TWorkflowOrchestrator.ApprovePlan(const APlanId, ATaskId: string);
begin
  if Assigned(FPlans) then
    FPlans.SetApproval(APlanId, ATaskId, 'approved');
end;

procedure TWorkflowOrchestrator.ApplyReviewVerdict(const AReviewBody: string;
  out AStatus: string);
var
  MaxRep: Integer;
begin
  if VerdictAccept(AReviewBody) then begin
    FPlans.SetVerification(FPlanId, FTaskId, True);
    if FPlans.MarkCompleted(FPlanId, FTaskId) then
      AStatus := 'accepted'
    else
      AStatus := 'idle';
    Exit;
  end;
  if VerdictChanges(AReviewBody) then begin
    MaxRep := MaxRepairRetries;
    if RepairCount >= MaxRep then begin
      FPlans.SetStatus(FPlanId, FTaskId, 'blocked', 'Repair limit reached');
      AStatus := 'blocked';
    end else
      AStatus := 'reviewed';
    Exit;
  end;
  AStatus := 'reviewed';
end;

function TWorkflowOrchestrator.RunNext: string;
var
  Stage: TWorkflowStage;
  Handoff, Text, Err, ToolOut: string;
  Item: TWorkflowArtifact;
  Task: TExecutionTaskRow;
begin
  Result := 'idle';
  if (FPlanId = '') or (FTaskId = '') then
    Exit;
  Stage := ResolveStage;
  case Stage of
    wsDone:
      Exit('accepted');
    wsStopped:
      begin
        if GetTaskRow(Task) and (Task.Status = 'blocked') then
          Exit('blocked');
        Exit('idle');
      end;
    wsAwaitApproval:
      Exit('awaiting approval');
  end;

  Handoff := HandoffText;

  case Stage of
    wsPlan:
      begin
        if not Assigned(FModel) then Exit;
        ApplyTraceContext(ROLE_PLANNER, 'plan');
        Text := FModel.Complete(ROLE_PLANNER, Handoff, FUserGoal);
        FillChar(Item, SizeOf(Item), 0);
        Item.PlanId := FPlanId;
        Item.TaskId := FTaskId;
        Item.Stage := 'plan';
        Item.Body := Text;
        Item.TraceId := '';
        if not FArtifacts.Add(Item, Err) then begin
          Result := Err;
          Exit;
        end;
        FPlans.SetApproval(FPlanId, FTaskId, 'pending');
        FPlans.SetStatus(FPlanId, FTaskId, 'pending', '');
        Exit('planned');
      end;
    wsImplement, wsRepair:
      begin
        if not Assigned(FModel) then Exit;
        if Stage = wsImplement then
          ApplyTraceContext(ROLE_CODER, 'implement')
        else
          ApplyTraceContext(ROLE_CODER, 'repair');
        Text := FModel.Complete(ROLE_CODER, Handoff, FUserGoal);
        if Pos('CALL write_file', Text) > 0 then begin
          if Assigned(FTools) then
            FTools.RunTool(ROLE_CODER, 'write_file', '{}', ToolOut);
        end;
        FillChar(Item, SizeOf(Item), 0);
        Item.PlanId := FPlanId;
        Item.TaskId := FTaskId;
        Item.Stage := 'implementation';
        Item.Body := Text;
        Item.TraceId := '';
        if not FArtifacts.Add(Item, Err) then begin
          Result := Err;
          Exit;
        end;
        Exit('implemented');
      end;
    wsReview:
      begin
        if not Assigned(FModel) then Exit;
        ApplyTraceContext(ROLE_REVIEWER, 'review');
        Text := FModel.Complete(ROLE_REVIEWER, Handoff, FUserGoal);
        FillChar(Item, SizeOf(Item), 0);
        Item.PlanId := FPlanId;
        Item.TaskId := FTaskId;
        Item.Stage := 'review';
        Item.Body := Text;
        Item.TraceId := '';
        if not FArtifacts.Add(Item, Err) then begin
          Result := Err;
          Exit;
        end;
        ApplyReviewVerdict(Text, Result);
        Exit;
      end;
  else
    Result := 'idle';
  end;
end;

end.