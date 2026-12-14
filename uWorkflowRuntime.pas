unit uWorkflowRuntime;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uWorkflowOrchestrator, uAgentEngine, uAgentRoles, uAppTypes, uAgentToolBase;

type
  TEngineWorkflowModel = class(TInterfacedObject, IWorkflowModel)
  private
    FEngine: TAgentEngine;
  public
    constructor Create(AEngine: TAgentEngine);
    function Complete(const ARoleId, AHandoff, AUserGoal: string): string;
  end;

  TEngineRoleToolRunner = class(TInterfacedObject, IRoleToolRunner)
  private
    FEngine: TAgentEngine;
    FWorkspaceId: string;
  public
    constructor Create(AEngine: TAgentEngine; const AWorkspaceId: string);
    function RunTool(const ARoleId, AToolName, AArgsJson: string; out AOutput: string): Boolean;
  end;

  TEngineWorkflowTraceContext = class(TInterfacedObject, IWorkflowTraceContext)
  private
    FEngine: TAgentEngine;
  public
    constructor Create(AEngine: TAgentEngine);
    procedure SetTraceContext(const ARoleId, AStage: string; ARevision: Integer);
  end;

implementation

constructor TEngineWorkflowModel.Create(AEngine: TAgentEngine);
begin
  inherited Create;
  FEngine := AEngine;
end;

function TEngineWorkflowModel.Complete(const ARoleId, AHandoff, AUserGoal: string): string;
begin
  if not Assigned(FEngine) then
    Exit('No agent engine');
  Result := FEngine.CompleteWorkflowTurn(ARoleId, AHandoff, AUserGoal);
end;

constructor TEngineRoleToolRunner.Create(AEngine: TAgentEngine; const AWorkspaceId: string);
begin
  inherited Create;
  FEngine := AEngine;
  FWorkspaceId := AWorkspaceId;
end;

function TEngineRoleToolRunner.RunTool(const ARoleId, AToolName, AArgsJson: string;
  out AOutput: string): Boolean;
var
  Reason: string;
  Res: TToolExecutionResult;
begin
  AOutput := '';
  if not TryAuthorizeTool(FWorkspaceId, ARoleId, AToolName, Reason) then begin
    AOutput := Reason;
    Exit(False);
  end;
  if not Assigned(FEngine) then begin
    AOutput := 'No agent engine';
    Exit(False);
  end;
  Res := FEngine.ExecuteToolDirect(AToolName, AArgsJson, wmAgent, ARoleId);
  AOutput := Res.Output;
  Result := Res.Success;
  if Result then
    FEngine.PersistWorkflowToolTrace(AToolName, AArgsJson, Res.Output, Res.Success);
end;

constructor TEngineWorkflowTraceContext.Create(AEngine: TAgentEngine);
begin
  inherited Create;
  FEngine := AEngine;
end;

procedure TEngineWorkflowTraceContext.SetTraceContext(const ARoleId, AStage: string;
  ARevision: Integer);
begin
  if Assigned(FEngine) then
    FEngine.SetWorkflowTraceContext(ARoleId, AStage, ARevision);
end;

end.