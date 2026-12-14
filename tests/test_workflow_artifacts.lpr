program test_workflow_artifacts;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uWorkflowHandoff;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-artifactstest-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

const
  WsId = 'test-ws-artifacts';
  SENTINEL = 'FULL_TRANSCRIPT_SENTINEL';

procedure TestHandoffUnitHygiene;
var
  Path, Src: string;
  SL: TStringList;
begin
  Path := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../uWorkflowHandoff.pas');
  if not FileExists(Path) then
    Fail('uWorkflowHandoff.pas not found at ' + Path);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Src := LowerCase(SL.Text);
    if Pos('uchatsessionstore', Src) > 0 then
      Fail('uWorkflowHandoff must not reference uChatSessionStore');
    if Pos('tchatmessage', Src) > 0 then
      Fail('uWorkflowHandoff must not reference TChatMessage');
    if Pos('listtranscript', Src) > 0 then
      Fail('uWorkflowHandoff must not reference ListTranscript');
  finally
    SL.Free;
  end;
end;

procedure TestArtifacts;
var
  Plans: IExecutionPlanRepository;
  Artifacts: IWorkflowArtifactRepository;
  Task: TExecutionTaskRow;
  Item, Big: TWorkflowArtifact;
  Items: TWorkflowArtifactRows;
  Handoff, Err: string;
  I: Integer;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    if TAppDatabase.SchemaVersion(adsWorkspace, WsId) <> 7 then
      Fail('Expected workspace schema version 7');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'workflow_artifacts') then
      Fail('Workspace missing workflow_artifacts table');

    Plans := TAppDatabase.ExecutionPlans(WsId);
    Plans.UpsertPlan('plan-1', 'Demo', '.plan/execution/plan-1');
  FillChar(Task, SizeOf(Task), 0);
    Task.PlanId := 'plan-1';
    Task.TaskId := 'task-1';
    Task.DisplayOrder := 1;
    Task.Title := 'Do work';
    Task.Status := 'pending';
    Task.DependsOnJson := '[]';
    Task.ApprovalStatus := 'none';
    Plans.UpsertTask(Task);

    Artifacts := TAppDatabase.WorkflowArtifacts(WsId);
    FillChar(Item, SizeOf(Item), 0);
    Item.Id := 'art-plan';
    Item.PlanId := 'plan-1';
    Item.TaskId := 'task-1';
    Item.Stage := 'plan';
    Item.Body := 'Plan body alpha';
    Item.TraceId := 'trace-plan';
    Item.CreatedAt := '2026-01-01T00:00:01Z';
    if not Artifacts.Add(Item, Err) or (Err <> '') then
      Fail('Add plan artifact: ' + Err);

    Item.Id := 'art-review';
    Item.Stage := 'review';
    Item.Body := 'Review body beta';
    Item.TraceId := 'trace-review';
    Item.CreatedAt := '2026-01-01T00:00:02Z';
    if not Artifacts.Add(Item, Err) or (Err <> '') then
      Fail('Add review artifact: ' + Err);

    if not Artifacts.Latest('plan-1', 'task-1', 'review', Item) then
      Fail('Latest review expected true');
    if Item.Body <> 'Review body beta' then
      Fail('Latest review body mismatch');

    Big.PlanId := 'plan-1';
    Big.TaskId := 'task-big';
    Big.Stage := 'plan';
    Big.Id := 'art-big';
    SetLength(Big.Body, 32001);
    for I := 1 to 32001 do
      Big.Body[I] := 'x';
    if Artifacts.Add(Big, Err) then
      Fail('Oversize body should be rejected');
    if Pos('32000', Err) = 0 then
      Fail('Oversize error should mention 32000');
    Artifacts.ListForTask('plan-1', 'task-big', Items);
    if Length(Items) <> 0 then
      Fail('Oversize attempt should leave task-big empty');
    Artifacts.ListForTask('plan-1', 'task-1', Items);
    if Length(Items) <> 2 then
      Fail(Format('task-1 expected 2 artifacts, got %d', [Length(Items)]));

    Handoff := BuildHandoff(Items);
    if Pos('[handoff stage=plan]', Handoff) = 0 then
      Fail('Handoff missing plan stage prefix');
    if Pos('[handoff stage=review]', Handoff) = 0 then
      Fail('Handoff missing review stage prefix');
    if Pos('Plan body alpha', Handoff) = 0 then
      Fail('Handoff missing plan body');
    if Pos('Review body beta', Handoff) = 0 then
      Fail('Handoff missing review body');
    if Pos('trace-plan', Handoff) = 0 then
      Fail('Handoff missing trace-plan');
    if Pos('trace-review', Handoff) = 0 then
      Fail('Handoff missing trace-review');
    if Pos(SENTINEL, Handoff) > 0 then
      Fail('Handoff must not contain transcript sentinel');

    Plans.DeletePlan('plan-1');
    Artifacts.ListForTask('plan-1', 'task-1', Items);
    if Length(Items) <> 0 then
      Fail('Artifacts should cascade delete with plan');
    if Artifacts.Latest('plan-1', 'task-1', 'review', Item) then
      Fail('Latest should be false after plan delete');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

begin
  TestHandoffUnitHygiene;
  TestArtifacts;
  WriteLn('Workflow artifact tests passed.');
end.