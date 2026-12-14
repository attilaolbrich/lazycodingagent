unit frmMultiAgentWorkspace;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  LcaPaintButton, LcaPaintComboBox, uAppTypes, LcaTheme, uFutureFeatureFormCommon,
  uAppDatabase, uRepositoryInterfaces;

type
  { TMultiAgentWorkspaceForm }
  TMultiAgentWorkspaceForm = class(TForm)
    lblTitle: TLabel;
    lblComingSoon: TLabel;
    lblSubtitle: TLabel;
    lblAgents: TLabel;
    lstAgents: TListBox;
    lblWorkflow: TLabel;
    cboWorkflow: TLcaPaintComboBox;
    pnlActions: TPanel;
    btnAddAgent: TLcaPaintButton;
    btnEditWorkflow: TLcaPaintButton;
    memRoadmap: TMemo;
    pnlBottom: TPanel;
    btnClose: TLcaPaintButton;
    procedure FormShow(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
  private
    FTheme: TThemeKind;
    FWorkspaceId: string;
    procedure ApplyTheme(ATheme: TThemeKind);
    procedure LoadRoles;
  public
    class function Execute(AOwner: TComponent; ATheme: TThemeKind;
      const AWorkspaceId, AWorkspaceName: string): Boolean;
  end;

implementation

{$R *.lfm}

class function TMultiAgentWorkspaceForm.Execute(AOwner: TComponent; ATheme: TThemeKind;
  const AWorkspaceId, AWorkspaceName: string): Boolean;
var
  Dlg: TMultiAgentWorkspaceForm;
begin
  Dlg := TMultiAgentWorkspaceForm.Create(AOwner);
  try
    Dlg.FTheme := ATheme;
    Dlg.FWorkspaceId := AWorkspaceId;
    if Trim(AWorkspaceName) <> '' then
      Dlg.lblSubtitle.Caption :=
        'Workspace: ' + AWorkspaceName + '. This workspace runs Planner, then human Approve, ' +
        'then Coder, then Reviewer. Repairs after the first implementation are limited (3). ' +
        'The reviewer cannot write files. Tool limits are enforced in the app. Custom roles ' +
        'are not editable yet.'
    else
      Dlg.lblSubtitle.Caption :=
        'Open a workspace to see the built-in agent roles. Execution-plan workflow runs ' +
        'from Workspace → Execution Plans (Approve and Run next).';
    Dlg.ApplyTheme(ATheme);
    Dlg.ShowModal;
    Result := True;
  finally
    Dlg.Free;
  end;
end;

procedure TMultiAgentWorkspaceForm.LoadRoles;
var
  Roles: TAgentRoleRows;
  I: Integer;
begin
  lstAgents.Items.Clear;
  if Trim(FWorkspaceId) = '' then begin
    lstAgents.Enabled := False;
    Exit;
  end;
  TAppDatabase.OpenWorkspace(FWorkspaceId);
  TAppDatabase.AgentRoles(FWorkspaceId).ListRoles(Roles);
  for I := 0 to High(Roles) do
    lstAgents.Items.Add(Roles[I].Name + ' — ' + Roles[I].Id);
  lstAgents.Enabled := lstAgents.Items.Count > 0;
end;

procedure TMultiAgentWorkspaceForm.ApplyTheme(ATheme: TThemeKind);
begin
  FTheme := ATheme;
  ApplyFutureFeatureDialogTheme(Self, ATheme, lblComingSoon, lblTitle, lblSubtitle,
    memRoadmap, pnlBottom);
  pnlActions.Color := ThemePalette(ATheme).Surface;
  lblAgents.Font.Color := ThemePalette(ATheme).Text;
  lblWorkflow.Font.Color := ThemePalette(ATheme).Text;
  ConfigureThemedListBox(lstAgents, ATheme);
end;

procedure TMultiAgentWorkspaceForm.FormShow(Sender: TObject);
begin
  lblTitle.Caption := 'Multi-Agent Workspace';
  memRoadmap.Visible := False;
  lblComingSoon.Visible := False;
  cboWorkflow.Items.Clear;
  cboWorkflow.Items.Add('Sequential: Plan → Approve → Code → Review');
  cboWorkflow.ItemIndex := 0;
  cboWorkflow.Enabled := False;
  btnAddAgent.Enabled := False;
  btnEditWorkflow.Enabled := False;
  memRoadmap.ReadOnly := True;
  LoadRoles;
end;

procedure TMultiAgentWorkspaceForm.btnCloseClick(Sender: TObject);
begin
  Close;
end;

end.