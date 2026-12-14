unit frmExecutionPlansConfig;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  LcaPaintButton, uAppTypes, LcaTheme, uFutureFeatureFormCommon, uAppDatabase,
  uRepositoryInterfaces, uExecutionPlanMarkdown, uWorkflowOrchestrator, uWorkflowRuntime,
  uAgentEngine;

type
  TOpenPlanEvidenceEvent = procedure(const ATraceId: string) of object;

  { TExecutionPlansConfigForm }
  TExecutionPlansConfigForm = class(TForm)
    lblTitle: TLabel;
    lblComingSoon: TLabel;
    lblSubtitle: TLabel;
    lblPlans: TLabel;
    lstPlans: TListBox;
    lblBlocker: TLabel;
    pnlActions: TPanel;
    cmbPlans: TComboBox;
    btnNewPlan: TLcaPaintButton;
    btnOpenTracker: TLcaPaintButton;
    btnRefresh: TLcaPaintButton;
    btnApprove: TLcaPaintButton;
    btnRunNext: TLcaPaintButton;
    memRoadmap: TMemo;
    pnlBottom: TPanel;
    btnClose: TLcaPaintButton;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
    procedure cmbPlansChange(Sender: TObject);
    procedure lstPlansClick(Sender: TObject);
    procedure btnNewPlanClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure btnApproveClick(Sender: TObject);
    procedure btnRunNextClick(Sender: TObject);
    procedure btnOpenEvidenceClick(Sender: TObject);
  private
    FTheme: TThemeKind;
    FWorkspaceId: string;
    FWorkspaceName: string;
    FWorkspaceRoot: string;
    FOpenEvidence: TOpenPlanEvidenceEvent;
    FPlanIds: TStringList;
    FPlanRepo: IExecutionPlanRepository;
    FEngine: TAgentEngine;
    FTasks: TExecutionTaskRows;
    function IsWorkflowStatusWord(const S: string): Boolean;
    procedure ApplyTheme(ATheme: TThemeKind);
    function HasWorkspace: Boolean;
    procedure SetNoWorkspaceState;
    procedure ReloadPlans;
    procedure ReloadPlansAndSelect(const APlanId: string);
    function SelectedPlanId: string;
    function SelectedTaskIndex: Integer;
    procedure ReloadTasks;
    procedure UpdateTaskSelectionUi;
    procedure WriteProgressForPlan(const APlanId: string);
    function PlanMarkdownDir(const APlanId: string): string;
  public
    class function Execute(AOwner: TComponent; ATheme: TThemeKind;
      const AWorkspaceId, AWorkspaceName, AWorkspaceRoot: string;
      AOpenEvidence: TOpenPlanEvidenceEvent; AEngine: TAgentEngine): Boolean;
  end;

implementation

{$R *.lfm}

class function TExecutionPlansConfigForm.Execute(AOwner: TComponent; ATheme: TThemeKind;
  const AWorkspaceId, AWorkspaceName, AWorkspaceRoot: string;
  AOpenEvidence: TOpenPlanEvidenceEvent; AEngine: TAgentEngine): Boolean;
var
  Dlg: TExecutionPlansConfigForm;
begin
  Dlg := TExecutionPlansConfigForm.Create(AOwner);
  try
    Dlg.FTheme := ATheme;
    Dlg.FWorkspaceId := AWorkspaceId;
    Dlg.FWorkspaceName := AWorkspaceName;
    Dlg.FWorkspaceRoot := AWorkspaceRoot;
    Dlg.FOpenEvidence := AOpenEvidence;
    Dlg.FEngine := AEngine;
    Dlg.ApplyTheme(ATheme);
    Dlg.ShowModal;
    Result := True;
  finally
    Dlg.Free;
  end;
end;

function TExecutionPlansConfigForm.HasWorkspace: Boolean;
begin
  Result := (Trim(FWorkspaceId) <> '') and (Trim(FWorkspaceRoot) <> '');
end;

function TExecutionPlansConfigForm.PlanMarkdownDir(const APlanId: string): string;
begin
  Result := '.plan/execution/' + APlanId;
end;

procedure TExecutionPlansConfigForm.SetNoWorkspaceState;
begin
  lblSubtitle.Caption := 'Open a workspace first.';
  lblBlocker.Caption := '';
  cmbPlans.Items.Clear;
  FPlanIds.Clear;
  SetLength(FTasks, 0);
  lstPlans.Items.Clear;
  btnNewPlan.Enabled := False;
  btnRefresh.Enabled := False;
  btnApprove.Enabled := False;
  btnRunNext.Enabled := False;
  btnOpenTracker.Enabled := False;
end;

function TExecutionPlansConfigForm.IsWorkflowStatusWord(const S: string): Boolean;
begin
  Result := (S = 'planned') or (S = 'awaiting approval') or (S = 'implemented') or
    (S = 'reviewed') or (S = 'accepted') or (S = 'blocked') or (S = 'idle');
end;

procedure TExecutionPlansConfigForm.ApplyTheme(ATheme: TThemeKind);
begin
  FTheme := ATheme;
  ApplyFutureFeatureDialogTheme(Self, ATheme, lblComingSoon, lblTitle, lblSubtitle,
    memRoadmap, pnlBottom);
  pnlActions.Color := ThemePalette(ATheme).Surface;
  lblPlans.Font.Color := ThemePalette(ATheme).Text;
  lblBlocker.Font.Color := ThemePalette(ATheme).TextMuted;
  ConfigureThemedListBox(lstPlans, ATheme);
  StyleComboBox(cmbPlans, ATheme);
end;

procedure TExecutionPlansConfigForm.FormCreate(Sender: TObject);
begin
  FPlanIds := TStringList.Create;
  SetLength(FTasks, 0);
  FPlanRepo := nil;
end;

procedure TExecutionPlansConfigForm.FormDestroy(Sender: TObject);
begin
  FPlanIds.Free;
end;

function TExecutionPlansConfigForm.SelectedPlanId: string;
var
  Idx: Integer;
begin
  Result := '';
  Idx := cmbPlans.ItemIndex;
  if (Idx < 0) or (Idx >= FPlanIds.Count) then Exit;
  Result := FPlanIds[Idx];
end;

function TExecutionPlansConfigForm.SelectedTaskIndex: Integer;
begin
  Result := lstPlans.ItemIndex;
end;

procedure TExecutionPlansConfigForm.WriteProgressForPlan(const APlanId: string);
begin
  if APlanId = '' then Exit;
  try
    WriteExecutionPlanProgress(FWorkspaceRoot, PlanMarkdownDir(APlanId), FTasks);
  except
    on E: Exception do
      MessageDlg(E.Message, mtError, [mbOK], 0);
  end;
end;

procedure TExecutionPlansConfigForm.ReloadTasks;
var
  PlanId: string;
  I: Integer;
  Line: string;
begin
  SetLength(FTasks, 0);
  lstPlans.Items.Clear;
  lblBlocker.Caption := '';
  PlanId := SelectedPlanId;
  if (PlanId = '') or not Assigned(FPlanRepo) then begin
    UpdateTaskSelectionUi;
    Exit;
  end;
  FPlanRepo.ListTasks(PlanId, FTasks);
  for I := 0 to High(FTasks) do begin
    Line := FTasks[I].TaskId + '  ' + FTasks[I].Status + '  ' + FTasks[I].Title;
    lstPlans.Items.Add(Line);
  end;
  WriteProgressForPlan(PlanId);
  if lstPlans.Items.Count > 0 then
    lstPlans.ItemIndex := 0;
  UpdateTaskSelectionUi;
end;

procedure TExecutionPlansConfigForm.UpdateTaskSelectionUi;
var
  Idx: Integer;
  CanApprove: Boolean;
begin
  Idx := SelectedTaskIndex;
  if (Idx < 0) or (Idx > High(FTasks)) then begin
    lblBlocker.Caption := '';
    btnApprove.Enabled := False;
    btnRunNext.Enabled := False;
    btnOpenTracker.Enabled := False;
    Exit;
  end;
  lblBlocker.Caption := FTasks[Idx].Blocker;
  CanApprove := (FTasks[Idx].ApprovalStatus = 'none') or
                (FTasks[Idx].ApprovalStatus = 'pending');
  btnApprove.Enabled := CanApprove and HasWorkspace;
  btnRunNext.Enabled := HasWorkspace and (FTasks[Idx].Status = 'pending') and
    Assigned(FEngine);
  btnOpenTracker.Enabled := HasWorkspace;
end;

procedure TExecutionPlansConfigForm.ReloadPlans;
var
  Titles: TStringList;
  I: Integer;
  PrevId: string;
begin
  PrevId := SelectedPlanId;
  cmbPlans.Items.Clear;
  FPlanIds.Clear;
  if not Assigned(FPlanRepo) then Exit;
  Titles := TStringList.Create;
  try
    FPlanRepo.ListPlans(FPlanIds, Titles);
    for I := 0 to Titles.Count - 1 do
      cmbPlans.Items.Add(Titles[I]);
  finally
    Titles.Free;
  end;
  if FPlanIds.Count = 0 then begin
    ReloadTasks;
    Exit;
  end;
  if PrevId <> '' then
    ReloadPlansAndSelect(PrevId)
  else begin
    cmbPlans.ItemIndex := 0;
    ReloadTasks;
  end;
end;

procedure TExecutionPlansConfigForm.ReloadPlansAndSelect(const APlanId: string);
var
  Idx: Integer;
begin
  Idx := FPlanIds.IndexOf(APlanId);
  if Idx < 0 then
    Idx := 0;
  cmbPlans.ItemIndex := Idx;
  ReloadTasks;
end;

procedure TExecutionPlansConfigForm.FormShow(Sender: TObject);
begin
  lblTitle.Caption := 'Execution Plans';
  if not HasWorkspace then begin
    SetNoWorkspaceState;
    Exit;
  end;
  lblSubtitle.Caption := 'Workspace: ' + FWorkspaceName +
    '. Session todos stay under Tasks & Plans on the nav rail.';
  TAppDatabase.OpenWorkspace(FWorkspaceId);
  FPlanRepo := TAppDatabase.ExecutionPlans(FWorkspaceId);
  btnNewPlan.Enabled := True;
  btnRefresh.Enabled := True;
  ReloadPlans;
end;

procedure TExecutionPlansConfigForm.cmbPlansChange(Sender: TObject);
begin
  ReloadTasks;
end;

procedure TExecutionPlansConfigForm.lstPlansClick(Sender: TObject);
begin
  UpdateTaskSelectionUi;
end;

procedure TExecutionPlansConfigForm.btnRefreshClick(Sender: TObject);
begin
  ReloadTasks;
end;

procedure TExecutionPlansConfigForm.btnNewPlanClick(Sender: TObject);
var
  Title, Id, MdDir: string;
begin
  if not HasWorkspace or not Assigned(FPlanRepo) then Exit;
  Title := '';
  if not InputQuery('New execution plan', 'Title:', Title) then Exit;
  if Trim(Title) = '' then Exit;
  Id := 'plan_' + IntToHex(GetTickCount64, 16);
  MdDir := PlanMarkdownDir(Id);
  FPlanRepo.UpsertPlan(Id, Title, MdDir);
  SetLength(FTasks, 0);
  try
    WriteExecutionPlanProgress(FWorkspaceRoot, MdDir, FTasks);
  except
    on E: Exception do begin
      MessageDlg(E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  ReloadPlansAndSelect(Id);
end;

procedure TExecutionPlansConfigForm.btnApproveClick(Sender: TObject);
var
  Idx: Integer;
  PlanId: string;
  Orch: TWorkflowOrchestrator;
begin
  if not HasWorkspace or not Assigned(FPlanRepo) then Exit;
  PlanId := SelectedPlanId;
  Idx := SelectedTaskIndex;
  if (PlanId = '') or (Idx < 0) or (Idx > High(FTasks)) then Exit;
  if not ((FTasks[Idx].ApprovalStatus = 'none') or
          (FTasks[Idx].ApprovalStatus = 'pending')) then
    Exit;
  Orch := TWorkflowOrchestrator.Create(FPlanRepo, nil, nil, nil, nil);
  try
    Orch.ApprovePlan(PlanId, FTasks[Idx].TaskId);
  finally
    Orch.Free;
  end;
  ReloadTasks;
end;

procedure TExecutionPlansConfigForm.btnRunNextClick(Sender: TObject);
var
  Idx: Integer;
  PlanId, Status: string;
  Orch: TWorkflowOrchestrator;
  Model: IWorkflowModel;
  Runner: IRoleToolRunner;
begin
  if not HasWorkspace or not Assigned(FPlanRepo) or not Assigned(FEngine) then Exit;
  PlanId := SelectedPlanId;
  Idx := SelectedTaskIndex;
  if (PlanId = '') or (Idx < 0) or (Idx > High(FTasks)) then Exit;
  if FTasks[Idx].Status <> 'pending' then Exit;
  Model := TEngineWorkflowModel.Create(FEngine);
  Runner := TEngineRoleToolRunner.Create(FEngine, FWorkspaceId);
  Orch := TWorkflowOrchestrator.Create(FPlanRepo, TAppDatabase.AgentRoles(FWorkspaceId),
    TAppDatabase.WorkflowArtifacts(FWorkspaceId), Model, Runner);
  try
    Orch.SetTraceContextTarget(TEngineWorkflowTraceContext.Create(FEngine));
    Orch.Start(PlanId, FTasks[Idx].TaskId, FTasks[Idx].Title);
    Status := Orch.RunNext;
    ReloadTasks;
    if not IsWorkflowStatusWord(Status) then
      lblBlocker.Caption := Status;
  finally
    Orch.Free;
  end;
end;

procedure TExecutionPlansConfigForm.btnOpenEvidenceClick(Sender: TObject);
var
  Idx: Integer;
  TraceId: string;
begin
  if not HasWorkspace then Exit;
  Idx := SelectedTaskIndex;
  if (Idx < 0) or (Idx > High(FTasks)) then Exit;
  TraceId := FTasks[Idx].EvidenceTraceId;
  if Trim(TraceId) = '' then begin
    MessageDlg('There is no trace yet.', mtInformation, [mbOK], 0);
    Exit;
  end;
  if Assigned(FOpenEvidence) then begin
    FOpenEvidence(TraceId);
    Close;
  end;
end;

procedure TExecutionPlansConfigForm.btnCloseClick(Sender: TObject);
begin
  Close;
end;

end.