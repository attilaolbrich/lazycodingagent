unit frmTheBrainConfig;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  LcaPaintButton, uAppTypes, LcaTheme, uFutureFeatureFormCommon, uAppDatabase,
  uBrainBackend, uRepositoryInterfaces, uSecurityManager;

type
  { TTheBrainConfigForm }
  TTheBrainConfigForm = class(TForm)
    lblTitle: TLabel;
    lblComingSoon: TLabel;
    lblSubtitle: TLabel;
    chkEnableBrain: TCheckBox;
    lblMemories: TLabel;
    lstMemories: TListBox;
    memCandidateEdit: TMemo;
    pnlActions: TPanel;
    btnReviewMemories: TLcaPaintButton;
    btnApprove: TLcaPaintButton;
    btnReject: TLcaPaintButton;
    chkRemoteBrain: TCheckBox;
    edtRemoteBrainUrl: TEdit;
    edtRemoteBrainKey: TEdit;
    memRoadmap: TMemo;
    pnlBottom: TPanel;
    btnClose: TLcaPaintButton;
    procedure FormShow(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
    procedure chkEnableBrainChange(Sender: TObject);
    procedure lstMemoriesClick(Sender: TObject);
    procedure btnApproveClick(Sender: TObject);
    procedure btnRejectClick(Sender: TObject);
    procedure chkRemoteBrainChange(Sender: TObject);
    procedure edtRemoteBrainUrlChange(Sender: TObject);
    procedure edtRemoteBrainKeyExit(Sender: TObject);
  private
    FTheme: TThemeKind;
    FWorkspaceId: string;
    FCandidateIds: TStringList;
    FBackend: IBrainBackend;
    procedure ApplyTheme(ATheme: TThemeKind);
    procedure SetWorkspaceControlsEnabled(AEnabled: Boolean);
    procedure LoadEnableSetting;
    procedure RefreshCandidates;
    procedure LoadRemoteBrainSettings;
    procedure ApplyRemoteBrainKeyHint;
  public
    destructor Destroy; override;
    class function Execute(AOwner: TComponent; ATheme: TThemeKind;
      const AWorkspaceId, AWorkspaceName: string): Boolean;
  end;

implementation

{$R *.lfm}

class function TTheBrainConfigForm.Execute(AOwner: TComponent; ATheme: TThemeKind;
  const AWorkspaceId, AWorkspaceName: string): Boolean;
var
  Dlg: TTheBrainConfigForm;
begin
  Dlg := TTheBrainConfigForm.Create(AOwner);
  try
    Dlg.FTheme := ATheme;
    Dlg.FWorkspaceId := Trim(AWorkspaceId);
    if Trim(AWorkspaceName) <> '' then
      Dlg.lblSubtitle.Caption := 'Workspace: ' + AWorkspaceName +
        '. Learning stays off until you enable The Brain below. A memory counts only after you Approve it.'
    else
      Dlg.lblSubtitle.Caption :=
        'Open a workspace to enable learning and review candidate memories.';
    Dlg.ApplyTheme(ATheme);
    Dlg.ShowModal;
    Result := True;
  finally
    Dlg.Free;
  end;
end;

destructor TTheBrainConfigForm.Destroy;
begin
  FCandidateIds.Free;
  inherited Destroy;
end;

procedure TTheBrainConfigForm.SetWorkspaceControlsEnabled(AEnabled: Boolean);
begin
  chkEnableBrain.Enabled := AEnabled;
  lstMemories.Enabled := AEnabled;
  memCandidateEdit.Enabled := AEnabled;
  btnApprove.Enabled := AEnabled;
  btnReject.Enabled := AEnabled;
end;

procedure TTheBrainConfigForm.LoadEnableSetting;
var
  V: string;
begin
  chkEnableBrain.OnChange := nil;
  try
    if FWorkspaceId = '' then begin
      chkEnableBrain.Checked := False;
      Exit;
    end;
    TAppDatabase.OpenGlobal;
    if TAppDatabase.GlobalSettings.TryGet('brain.enabled.' + FWorkspaceId, V) then
      chkEnableBrain.Checked := V = '1'
    else
      chkEnableBrain.Checked := False;
  finally
    chkEnableBrain.OnChange := @chkEnableBrainChange;
  end;
end;

procedure TTheBrainConfigForm.RefreshCandidates;
var
  Rows: TBrainMemories;
  I: Integer;
begin
  FCandidateIds.Clear;
  lstMemories.Items.Clear;
  memCandidateEdit.Clear;
  if FWorkspaceId = '' then
    Exit;
  FBackend.List(FWorkspaceId, 'workspace', 'candidate', Rows);
  for I := 0 to High(Rows) do begin
    FCandidateIds.Add(Rows[I].Id);
    lstMemories.Items.Add(Rows[I].Body);
  end;
end;

procedure TTheBrainConfigForm.ApplyTheme(ATheme: TThemeKind);
begin
  FTheme := ATheme;
  ApplyFutureFeatureDialogTheme(Self, ATheme, lblComingSoon, lblTitle, lblSubtitle,
    memRoadmap, pnlBottom);
  pnlActions.Color := ThemePalette(ATheme).Surface;
  lblMemories.Font.Color := ThemePalette(ATheme).Text;
  chkEnableBrain.Font.Color := ThemePalette(ATheme).Text;
  chkRemoteBrain.Font.Color := ThemePalette(ATheme).Text;
  ConfigureThemedListBox(lstMemories, ATheme);
  ConfigureThemedMemo(memCandidateEdit, ATheme);
end;

procedure TTheBrainConfigForm.ApplyRemoteBrainKeyHint;
var
  Stored: string;
begin
  edtRemoteBrainKey.Text := '';
  if TAppDatabase.GlobalSettings.TryGet('remote.brain.api_key', Stored) and
     (Trim(DecryptSecret(Stored)) <> '') then
    edtRemoteBrainKey.TextHint := 'saved'
  else
    edtRemoteBrainKey.TextHint := '';
end;

procedure TTheBrainConfigForm.LoadRemoteBrainSettings;
var
  V, Url: string;
begin
  chkRemoteBrain.OnChange := nil;
  edtRemoteBrainUrl.OnChange := nil;
  try
    TAppDatabase.OpenGlobal;
    if TAppDatabase.GlobalSettings.TryGet('remote.brain.enabled', V) then
      chkRemoteBrain.Checked := V = '1'
    else
      chkRemoteBrain.Checked := False;
    Url := '';
    if TAppDatabase.GlobalSettings.TryGet('remote.brain.url', Url) then
      edtRemoteBrainUrl.Text := Url
    else
      edtRemoteBrainUrl.Text := '';
    ApplyRemoteBrainKeyHint;
  finally
    chkRemoteBrain.OnChange := @chkRemoteBrainChange;
    edtRemoteBrainUrl.OnChange := @edtRemoteBrainUrlChange;
  end;
end;

procedure TTheBrainConfigForm.chkRemoteBrainChange(Sender: TObject);
begin
  TAppDatabase.OpenGlobal;
  if chkRemoteBrain.Checked then
    TAppDatabase.GlobalSettings.SetString('remote.brain.enabled', '1')
  else
    TAppDatabase.GlobalSettings.SetString('remote.brain.enabled', '0');
end;

procedure TTheBrainConfigForm.edtRemoteBrainUrlChange(Sender: TObject);
begin
  TAppDatabase.OpenGlobal;
  TAppDatabase.GlobalSettings.SetString('remote.brain.url', Trim(edtRemoteBrainUrl.Text));
end;

procedure TTheBrainConfigForm.edtRemoteBrainKeyExit(Sender: TObject);
var
  Plain: string;
begin
  Plain := Trim(edtRemoteBrainKey.Text);
  if Plain = '' then
    Exit;
  TAppDatabase.OpenGlobal;
  TAppDatabase.GlobalSettings.SetString('remote.brain.api_key', EncryptSecret(Plain));
  edtRemoteBrainKey.Text := '';
  ApplyRemoteBrainKeyHint;
end;

procedure TTheBrainConfigForm.FormShow(Sender: TObject);
begin
  LoadRemoteBrainSettings;
  lblTitle.Caption := NavigationFutureFeatureTitle(niTheBrain);
  FillFutureFeatureRoadmapMemo(niTheBrain, memRoadmap);
  FCandidateIds := TStringList.Create;
  FBackend := CreateBrainBackend;
  btnReviewMemories.Enabled := False;
  memRoadmap.ReadOnly := True;
  if FWorkspaceId = '' then begin
    chkEnableBrain.Checked := False;
    SetWorkspaceControlsEnabled(False);
    lstMemories.Items.Clear;
  end else begin
    SetWorkspaceControlsEnabled(True);
    LoadEnableSetting;
    RefreshCandidates;
  end;
end;

procedure TTheBrainConfigForm.chkEnableBrainChange(Sender: TObject);
begin
  if FWorkspaceId = '' then
    Exit;
  TAppDatabase.OpenGlobal;
  if chkEnableBrain.Checked then
    TAppDatabase.GlobalSettings.SetString('brain.enabled.' + FWorkspaceId, '1')
  else
    TAppDatabase.GlobalSettings.SetString('brain.enabled.' + FWorkspaceId, '0');
end;

procedure TTheBrainConfigForm.lstMemoriesClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := lstMemories.ItemIndex;
  if (Idx < 0) or (Idx >= FCandidateIds.Count) then begin
    memCandidateEdit.Clear;
    Exit;
  end;
  memCandidateEdit.Text := lstMemories.Items[Idx];
end;

procedure TTheBrainConfigForm.btnApproveClick(Sender: TObject);
var
  Idx: Integer;
  Id, Body, Err: string;
begin
  if FWorkspaceId = '' then
    Exit;
  Idx := lstMemories.ItemIndex;
  if (Idx < 0) or (Idx >= FCandidateIds.Count) then
    Exit;
  Id := FCandidateIds[Idx];
  Body := Trim(memCandidateEdit.Text);
  if Body <> '' then
    if not FBackend.UpdateBody(FWorkspaceId, Id, Body, Err) then
      Exit;
  if not FBackend.SetStatus(FWorkspaceId, Id, 'approved', Err) then
    Exit;
  RefreshCandidates;
end;

procedure TTheBrainConfigForm.btnRejectClick(Sender: TObject);
var
  Idx: Integer;
  Id, Err: string;
begin
  if FWorkspaceId = '' then
    Exit;
  Idx := lstMemories.ItemIndex;
  if (Idx < 0) or (Idx >= FCandidateIds.Count) then
    Exit;
  Id := FCandidateIds[Idx];
  if not FBackend.SetStatus(FWorkspaceId, Id, 'rejected', Err) then
    Exit;
  RefreshCandidates;
end;

procedure TTheBrainConfigForm.btnCloseClick(Sender: TObject);
begin
  Close;
end;

end.