unit frmKnowledgeBaseConfig;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls, Spin,
  LcaPaintButton, LcaPaintComboBox, uAppTypes, LcaTheme, uFutureFeatureFormCommon,
  uRepositoryInterfaces, uAppDatabase, uKnowledgeBackend, uKnowledgeIngest,
  uEmbeddingProvider, uSecurityManager, LcaThemedMessageBox, fpjson, jsonparser;

type
  { TKnowledgeBaseConfigForm }
  TKnowledgeBaseConfigForm = class(TForm)
    lblTitle: TLabel;
    lblComingSoon: TLabel;
    lblSubtitle: TLabel;
    lblSources: TLabel;
    lstSources: TListBox;
    lblSourceType: TLabel;
    cboSourceType: TLcaPaintComboBox;
    pnlActions: TPanel;
    btnAddSource: TLcaPaintButton;
    btnRemove: TLcaPaintButton;
    btnReindex: TLcaPaintButton;
    btnDisable: TLcaPaintButton;
    btnCancel: TLcaPaintButton;
    pnlPaste: TPanel;
    pnlUrlBar: TPanel;
    edtUrl: TEdit;
    seDepth: TSpinEdit;
    pnlConfluence: TPanel;
    edtConfBase: TEdit;
    edtConfPage: TEdit;
    edtConfToken: TEdit;
    memPaste: TMemo;
    lblLastError: TLabel;
    chkRemoteKnowledge: TCheckBox;
    edtRemoteKnowledgeUrl: TEdit;
    edtRemoteKnowledgeKey: TEdit;
    memRoadmap: TMemo;
    pnlBottom: TPanel;
    btnClose: TLcaPaintButton;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
    procedure btnAddSourceClick(Sender: TObject);
    procedure btnRemoveClick(Sender: TObject);
    procedure btnReindexClick(Sender: TObject);
    procedure btnDisableClick(Sender: TObject);
    procedure btnCancelClick(Sender: TObject);
    procedure cboSourceTypeChange(Sender: TObject);
    procedure lstSourcesClick(Sender: TObject);
    procedure chkRemoteKnowledgeChange(Sender: TObject);
    procedure edtRemoteKnowledgeUrlChange(Sender: TObject);
    procedure edtRemoteKnowledgeKeyExit(Sender: TObject);
  private
    FTheme: TThemeKind;
    FWorkspaceId: string;
    FWorkspaceName: string;
    FWorkspaceRoot: string;
    FSourceIds: TStringList;
    FSourceKinds: TStringList;
    FSourceUris: TStringList;
    FJobId: string;
    FRunning: Boolean;
    FDestroying: Boolean;
    FIndexThread: TThread;
    FPendingError: string;
    procedure ApplyTheme(ATheme: TThemeKind);
    function HasWorkspace: Boolean;
    function SelectedSourceIndex: Integer;
    procedure RefreshSources;
    procedure UpdateActionButtons;
    procedure ApplyConfluenceTokenHint(const ASourceId: string);
    procedure LoadRemoteKnowledgeSettings;
    procedure ApplyRemoteKnowledgeKeyHint;
    procedure LoadSelectedConfluenceSource;
    procedure SetNoWorkspaceState;
    procedure StopWorkerAndWait;
    procedure StartIndexWorker(AEmbedOnly: Boolean; const AReq: TIngestRequest;
      ADocIds: TStringList);
    procedure OnIndexFinished(Sender: TObject);
    class function NormalizeLocator(const ALocator: string): string;
  public
    class function Execute(AOwner: TComponent; ATheme: TThemeKind;
      const AWorkspaceId, AWorkspaceName, AWorkspaceRoot: string): Boolean;
  end;

implementation

{$R *.lfm}

type
  TKnowledgeIndexThread = class(TThread)
  private
    FWorkspaceId: string;
    FRequest: TIngestRequest;
    FEmbedOnly: Boolean;
    FDocIds: TStringList;
    FJobId: string;
    FIngest: IKnowledgeIngest;
    FCancelEmbed: Boolean;
    FErrorMsg: string;
    FOnDone: TNotifyEvent;
    function CheckCancelled: Boolean;
    function MakeProvider(out AProvider: IEmbeddingProvider; out AErr: string): Boolean;
    procedure FinishOnMain;
  public
    constructor Create(const AWorkspaceId: string; const AReq: TIngestRequest;
      AEmbedOnly: Boolean; ADocIds: TStringList; AOnDone: TNotifyEvent);
    destructor Destroy; override;
    procedure Execute; override;
    procedure RequestCancelEmbed;
    property JobId: string read FJobId;
    property CompletionError: string read FErrorMsg;
  end;

function ThreadNormalizeLocator(const ALocator: string): string;
begin
  Result := StringReplace(ALocator, PathDelim, '/', [rfReplaceAll]);
end;

constructor TKnowledgeIndexThread.Create(const AWorkspaceId: string;
  const AReq: TIngestRequest; AEmbedOnly: Boolean; ADocIds: TStringList;
  AOnDone: TNotifyEvent);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FWorkspaceId := AWorkspaceId;
  FRequest := AReq;
  FEmbedOnly := AEmbedOnly;
  FDocIds := TStringList.Create;
  if ADocIds <> nil then
    FDocIds.Assign(ADocIds);
  FJobId := '';
  FIngest := CreateKnowledgeIngest;
  FCancelEmbed := False;
  FErrorMsg := '';
  FOnDone := AOnDone;
end;

destructor TKnowledgeIndexThread.Destroy;
begin
  FDocIds.Free;
  inherited Destroy;
end;

procedure TKnowledgeIndexThread.RequestCancelEmbed;
begin
  FCancelEmbed := True;
end;

function TKnowledgeIndexThread.CheckCancelled: Boolean;
var
  Job: TIngestJobRow;
begin
  if FCancelEmbed then
    Exit(True);
  if FJobId <> '' then
    Result := FIngest.GetJob(FWorkspaceId, FJobId, Job) and
      (Job.Cancelled or SameText(Job.Status, 'cancelled'))
  else
    Result := False;
end;

function TKnowledgeIndexThread.MakeProvider(out AProvider: IEmbeddingProvider;
  out AErr: string): Boolean;
var
  Kind, Endpoint, StoredKey, Key: string;
  Vec: TEmbeddingVector;
begin
  AErr := '';
  if TAppDatabase.GlobalSettings.TryGet('embed.provider', Kind) and
     SameText(Trim(Kind), 'http') then begin
    Endpoint := '';
    Key := '';
    TAppDatabase.GlobalSettings.TryGet('embed.endpoint', Endpoint);
    if TAppDatabase.GlobalSettings.TryGet('embed.api_key', StoredKey) then
      Key := DecryptSecret(StoredKey);
    AProvider := CreateHttpEmbeddingProvider(Endpoint, Key, 30000);
  end else
    AProvider := CreateDeterministicEmbedding;
  Result := AProvider.Embed('knowledge', Vec, AErr);
end;

procedure TKnowledgeIndexThread.FinishOnMain;
begin
  if Assigned(FOnDone) then
    FOnDone(Self);
end;

procedure TKnowledgeIndexThread.Execute;
var
  Store: IKnowledgeStore;
  Job: TIngestJobRow;
  Provider: IEmbeddingProvider;
  ProbeErr: string;
  DocIds, Titles, Locs: TStringList;
  DocId, DocHash: string;
  Loc, SourceId: string;
  I: Integer;
begin
  try
    TAppDatabase.OpenWorkspace(FWorkspaceId);
    Store := TAppDatabase.KnowledgeStore(FWorkspaceId);
    if not FEmbedOnly then begin
      FJobId := FIngest.Start(FWorkspaceId, FRequest);
      if not FIngest.GetJob(FWorkspaceId, FJobId, Job) then begin
        FErrorMsg := 'Ingest job not found.';
        Exit;
      end;
      if SameText(Job.Status, 'error') then begin
        FErrorMsg := Job.ErrorMessage;
        Exit;
      end;
      if Job.Cancelled or SameText(Job.Status, 'cancelled') then begin
        FErrorMsg := 'Cancelled.';
        Exit;
      end;
      if not SameText(Job.Status, 'done') then begin
        FErrorMsg := 'Ingest finished with status: ' + Job.Status;
        Exit;
      end;
    end;

    if not MakeProvider(Provider, ProbeErr) then begin
      FErrorMsg := ProbeErr;
      Exit;
    end;

    DocIds := TStringList.Create;
    try
      if FEmbedOnly then
        DocIds.Assign(FDocIds)
      else if SameText(FRequest.Kind, 'file') then begin
        Loc := ThreadNormalizeLocator(FRequest.Locator);
        SourceId := 'file:' + Loc;
        if Store.FindDocumentByLoc(SourceId, Loc, DocId, DocHash) then
          DocIds.Add(DocId);
      end else if SameText(FRequest.Kind, 'text') then begin
        Titles := TStringList.Create;
        Locs := TStringList.Create;
        try
          Store.ListDocuments('text', DocIds, Titles, Locs);
        finally
          Titles.Free;
          Locs.Free;
        end;
      end;

      for I := 0 to DocIds.Count - 1 do
        EmbedMissingChunks(Store, Provider, DocIds[I], @CheckCancelled);
      if CheckCancelled then
        FErrorMsg := 'Cancelled.';
    finally
      DocIds.Free;
    end;
  except
    on E: Exception do
      FErrorMsg := E.Message;
  end;
  Synchronize(@FinishOnMain);
end;

class function TKnowledgeBaseConfigForm.NormalizeLocator(const ALocator: string): string;
begin
  Result := StringReplace(ALocator, PathDelim, '/', [rfReplaceAll]);
end;

class function TKnowledgeBaseConfigForm.Execute(AOwner: TComponent; ATheme: TThemeKind;
  const AWorkspaceId, AWorkspaceName, AWorkspaceRoot: string): Boolean;
var
  Dlg: TKnowledgeBaseConfigForm;
begin
  Dlg := TKnowledgeBaseConfigForm.Create(AOwner);
  try
    Dlg.FTheme := ATheme;
    Dlg.FWorkspaceId := AWorkspaceId;
    Dlg.FWorkspaceName := AWorkspaceName;
    Dlg.FWorkspaceRoot := AWorkspaceRoot;
    Dlg.ApplyTheme(ATheme);
    Dlg.ShowModal;
    Result := True;
  finally
    Dlg.Free;
  end;
end;

function TKnowledgeBaseConfigForm.HasWorkspace: Boolean;
begin
  Result := (Trim(FWorkspaceId) <> '') and (Trim(FWorkspaceRoot) <> '');
end;

function TKnowledgeBaseConfigForm.SelectedSourceIndex: Integer;
begin
  Result := lstSources.ItemIndex;
  if (Result < 0) or (Result >= FSourceIds.Count) then
    Result := -1;
end;

procedure TKnowledgeBaseConfigForm.ApplyTheme(ATheme: TThemeKind);
begin
  FTheme := ATheme;
  ApplyFutureFeatureDialogTheme(Self, ATheme, lblComingSoon, lblTitle, lblSubtitle,
    memRoadmap, pnlBottom);
  pnlActions.Color := ThemePalette(ATheme).Surface;
  pnlPaste.Color := ThemePalette(ATheme).Surface;
  lblSources.Font.Color := ThemePalette(ATheme).Text;
  lblSourceType.Font.Color := ThemePalette(ATheme).Text;
  lblLastError.Font.Color := ThemePalette(ATheme).TextMuted;
  ConfigureThemedListBox(lstSources, ATheme);
  ConfigureThemedMemo(memPaste, ATheme);
  cboSourceType.ApplyTheme(ATheme);
end;

procedure TKnowledgeBaseConfigForm.FormCreate(Sender: TObject);
begin
  FSourceIds := TStringList.Create;
  FSourceKinds := TStringList.Create;
  FSourceUris := TStringList.Create;
  FJobId := '';
  FRunning := False;
  FDestroying := False;
  FIndexThread := nil;
end;

procedure TKnowledgeBaseConfigForm.FormDestroy(Sender: TObject);
begin
  FDestroying := True;
  StopWorkerAndWait;
  FSourceIds.Free;
  FSourceKinds.Free;
  FSourceUris.Free;
end;

procedure TKnowledgeBaseConfigForm.StopWorkerAndWait;
var
  Th: TKnowledgeIndexThread;
begin
  if FIndexThread = nil then
    Exit;
  Th := TKnowledgeIndexThread(FIndexThread);
  if FJobId <> '' then
    CreateKnowledgeIngest.RequestCancel(FWorkspaceId, FJobId);
  Th.RequestCancelEmbed;
  FIndexThread.WaitFor;
  FIndexThread.Free;
  FIndexThread := nil;
  FJobId := '';
  FRunning := False;
end;

procedure TKnowledgeBaseConfigForm.OnIndexFinished(Sender: TObject);
begin
  if FDestroying then
    Exit;
  if (FIndexThread = nil) or (Sender <> FIndexThread) then
    Exit;
  if FPendingError = '' then
    FPendingError := TKnowledgeIndexThread(FIndexThread).CompletionError;
  if FIndexThread <> nil then begin
    FIndexThread.Free;
    FIndexThread := nil;
  end;
  FJobId := '';
  FRunning := False;
  lblLastError.Caption := FPendingError;
  FPendingError := '';
  UpdateActionButtons;
  RefreshSources;
end;

procedure TKnowledgeBaseConfigForm.StartIndexWorker(AEmbedOnly: Boolean;
  const AReq: TIngestRequest; ADocIds: TStringList);
var
  Th: TKnowledgeIndexThread;
begin
  if FRunning then
    Exit;
  FPendingError := '';
  lblLastError.Caption := '';
  FJobId := '';
  Th := TKnowledgeIndexThread.Create(FWorkspaceId, AReq, AEmbedOnly, ADocIds,
    @OnIndexFinished);
  FIndexThread := Th;
  FRunning := True;
  UpdateActionButtons;
  Th.Start;
end;

procedure TKnowledgeBaseConfigForm.SetNoWorkspaceState;
begin
  lblSubtitle.Caption := 'Open a workspace first.';
  lstSources.Items.Clear;
  FSourceIds.Clear;
  FSourceKinds.Clear;
  FSourceUris.Clear;
  lblLastError.Caption := '';
  btnAddSource.Enabled := False;
  btnRemove.Enabled := False;
  btnReindex.Enabled := False;
  btnDisable.Enabled := False;
  btnCancel.Enabled := False;
  cboSourceType.Enabled := False;
  memPaste.Enabled := False;
  pnlUrlBar.Visible := False;
  edtUrl.Enabled := False;
  lstSources.Enabled := False;
end;

procedure TKnowledgeBaseConfigForm.RefreshSources;
var
  I: Integer;
  Ids, Kinds, Uris: TStringList;
begin
  lstSources.Items.Clear;
  FSourceIds.Clear;
  FSourceKinds.Clear;
  FSourceUris.Clear;
  if not HasWorkspace then
    Exit;
  Ids := TStringList.Create;
  Kinds := TStringList.Create;
  Uris := TStringList.Create;
  try
    CreateKnowledgeBackend.ListSources(FWorkspaceId, Ids, Kinds, Uris);
    for I := 0 to Ids.Count - 1 do begin
      FSourceIds.Add(Ids[I]);
      FSourceKinds.Add(Kinds[I]);
      FSourceUris.Add(Uris[I]);
      lstSources.Items.Add(Ids[I] + ' — ' + Kinds[I] + ' — ' + Uris[I]);
    end;
  finally
    Ids.Free;
    Kinds.Free;
    Uris.Free;
  end;
  lstSources.ItemIndex := -1;
end;

procedure TKnowledgeBaseConfigForm.UpdateActionButtons;
var
  Idx, TypeIdx: Integer;
  Running: Boolean;
begin
  Running := FRunning;
  btnCancel.Enabled := Running;
  if not HasWorkspace then
    Exit;
  TypeIdx := cboSourceType.ItemIndex;
  if TypeIdx < 0 then
    TypeIdx := 0;
  if Running then begin
    btnAddSource.Enabled := False;
    btnRemove.Enabled := False;
    btnReindex.Enabled := False;
    btnDisable.Enabled := False;
    cboSourceType.Enabled := False;
    memPaste.Enabled := False;
    pnlUrlBar.Visible := False;
    pnlConfluence.Visible := False;
    edtUrl.Enabled := False;
    lstSources.Enabled := False;
    Exit;
  end;
  lstSources.Enabled := True;
  cboSourceType.Enabled := True;
  pnlUrlBar.Visible := (TypeIdx = 2);
  edtUrl.Enabled := (TypeIdx = 2);
  seDepth.Enabled := (TypeIdx = 2);
  pnlConfluence.Visible := (TypeIdx = 4);
  memPaste.Visible := not pnlConfluence.Visible;
  if (TypeIdx = 0) or (TypeIdx = 1) or (TypeIdx = 3) then
    btnAddSource.Enabled := True
  else if TypeIdx = 2 then
    btnAddSource.Enabled := Trim(edtUrl.Text) <> ''
  else if TypeIdx = 4 then
    btnAddSource.Enabled := (Trim(edtConfBase.Text) <> '') and (Trim(edtConfPage.Text) <> '')
  else
    btnAddSource.Enabled := False;
  memPaste.Enabled := (TypeIdx = 1);
  Idx := SelectedSourceIndex;
  btnRemove.Enabled := Idx >= 0;
  btnDisable.Enabled := Idx >= 0;
  if Idx >= 0 then
    btnReindex.Enabled := SameText(FSourceKinds[Idx], 'file') or
      SameText(FSourceKinds[Idx], 'text') or SameText(FSourceKinds[Idx], 'url') or
      SameText(FSourceKinds[Idx], 'pdf') or SameText(FSourceKinds[Idx], 'confluence')
  else
    btnReindex.Enabled := False;
end;

procedure TKnowledgeBaseConfigForm.ApplyConfluenceTokenHint(const ASourceId: string);
var
  Stored: string;
begin
  edtConfToken.Text := '';
  if TAppDatabase.GlobalSettings.TryGet('confluence.token.' + ASourceId, Stored) and
     IsEncryptedSecretBlob(Stored) then
    edtConfToken.TextHint := 'saved'
  else
    edtConfToken.TextHint := 'Bearer API token';
end;

procedure TKnowledgeBaseConfigForm.ApplyRemoteKnowledgeKeyHint;
var
  Stored: string;
begin
  edtRemoteKnowledgeKey.Text := '';
  if TAppDatabase.GlobalSettings.TryGet('remote.knowledge.api_key', Stored) and
     (Trim(DecryptSecret(Stored)) <> '') then
    edtRemoteKnowledgeKey.TextHint := 'saved'
  else
    edtRemoteKnowledgeKey.TextHint := '';
end;

procedure TKnowledgeBaseConfigForm.LoadRemoteKnowledgeSettings;
var
  V, Url: string;
begin
  chkRemoteKnowledge.OnChange := nil;
  edtRemoteKnowledgeUrl.OnChange := nil;
  try
    TAppDatabase.OpenGlobal;
    if TAppDatabase.GlobalSettings.TryGet('remote.knowledge.enabled', V) then
      chkRemoteKnowledge.Checked := V = '1'
    else
      chkRemoteKnowledge.Checked := False;
    Url := '';
    if TAppDatabase.GlobalSettings.TryGet('remote.knowledge.url', Url) then
      edtRemoteKnowledgeUrl.Text := Url
    else
      edtRemoteKnowledgeUrl.Text := '';
    ApplyRemoteKnowledgeKeyHint;
  finally
    chkRemoteKnowledge.OnChange := @chkRemoteKnowledgeChange;
    edtRemoteKnowledgeUrl.OnChange := @edtRemoteKnowledgeUrlChange;
  end;
end;

procedure TKnowledgeBaseConfigForm.chkRemoteKnowledgeChange(Sender: TObject);
begin
  TAppDatabase.OpenGlobal;
  if chkRemoteKnowledge.Checked then
    TAppDatabase.GlobalSettings.SetString('remote.knowledge.enabled', '1')
  else
    TAppDatabase.GlobalSettings.SetString('remote.knowledge.enabled', '0');
end;

procedure TKnowledgeBaseConfigForm.edtRemoteKnowledgeUrlChange(Sender: TObject);
begin
  TAppDatabase.OpenGlobal;
  TAppDatabase.GlobalSettings.SetString('remote.knowledge.url', Trim(edtRemoteKnowledgeUrl.Text));
end;

procedure TKnowledgeBaseConfigForm.edtRemoteKnowledgeKeyExit(Sender: TObject);
var
  Plain: string;
begin
  Plain := Trim(edtRemoteKnowledgeKey.Text);
  if Plain = '' then
    Exit;
  TAppDatabase.OpenGlobal;
  TAppDatabase.GlobalSettings.SetString('remote.knowledge.api_key', EncryptSecret(Plain));
  edtRemoteKnowledgeKey.Text := '';
  ApplyRemoteKnowledgeKeyHint;
end;

procedure TKnowledgeBaseConfigForm.LoadSelectedConfluenceSource;
var
  Idx: Integer;
  ConfigJson, BaseUrl: string;
  J: TJSONData;
  O: TJSONObject;
  Parser: TJSONParser;
begin
  Idx := SelectedSourceIndex;
  if (Idx < 0) or not SameText(FSourceKinds[Idx], 'confluence') then
    Exit;
  edtConfPage.Text := FSourceUris[Idx];
  edtConfBase.Text := '';
  if TAppDatabase.KnowledgeStore(FWorkspaceId).GetSourceConfig(FSourceIds[Idx], ConfigJson) then begin
    Parser := TJSONParser.Create(ConfigJson);
    try
      J := Parser.Parse;
      if J is TJSONObject then begin
        O := TJSONObject(J);
        BaseUrl := O.Get('baseUrl', '');
        edtConfBase.Text := BaseUrl;
      end;
      J.Free;
    finally
      Parser.Free;
    end;
  end;
  ApplyConfluenceTokenHint(FSourceIds[Idx]);
end;

procedure TKnowledgeBaseConfigForm.FormShow(Sender: TObject);
begin
  LoadRemoteKnowledgeSettings;
  lblTitle.Caption := NavigationFutureFeatureTitle(niKnowledgeBase);
  cboSourceType.Items.Clear;
  cboSourceType.Items.Add('Markdown or text file');
  cboSourceType.Items.Add('Pasted text');
  cboSourceType.Items.Add('Website URL');
  cboSourceType.Items.Add('PDF document');
  cboSourceType.Items.Add('Confluence page');
  cboSourceType.ItemIndex := 0;
  if HasWorkspace then begin
    lblSubtitle.Caption := 'Workspace: ' + FWorkspaceName;
    RefreshSources;
    lblLastError.Caption := '';
    lstSources.Enabled := True;
    cboSourceType.Enabled := True;
  end else
    SetNoWorkspaceState;
  UpdateActionButtons;
end;

procedure TKnowledgeBaseConfigForm.cboSourceTypeChange(Sender: TObject);
begin
  UpdateActionButtons;
end;

procedure TKnowledgeBaseConfigForm.lstSourcesClick(Sender: TObject);
begin
  LoadSelectedConfluenceSource;
  UpdateActionButtons;
end;

procedure TKnowledgeBaseConfigForm.btnAddSourceClick(Sender: TObject);
var
  Dlg: TOpenDialog;
  Req: TIngestRequest;
  Loc, RootNorm, FullPath: string;
begin
  if not HasWorkspace or FRunning then
    Exit;
  FillChar(Req, SizeOf(Req), 0);
  Req.WorkspaceRoot := FWorkspaceRoot;
  if cboSourceType.ItemIndex = 0 then begin
    Dlg := TOpenDialog.Create(nil);
    try
      Dlg.Filter := 'Markdown and text (*.md;*.txt)|*.md;*.txt';
      if not Dlg.Execute then
        Exit;
      FullPath := ExpandFileName(Dlg.FileName);
      RootNorm := IncludeTrailingPathDelimiter(ExpandFileName(FWorkspaceRoot));
      if (Length(FullPath) >= Length(RootNorm)) and
         SameText(Copy(FullPath, 1, Length(RootNorm)), RootNorm) then
        Loc := NormalizeLocator(ExtractRelativePath(RootNorm, FullPath))
      else
        Loc := NormalizeLocator(FullPath);
      Req.Kind := 'file';
      Req.Locator := Loc;
    finally
      Dlg.Free;
    end;
  end else if cboSourceType.ItemIndex = 1 then begin
    if Trim(memPaste.Text) = '' then begin
      lblLastError.Caption := 'Paste some text first.';
      Exit;
    end;
    Req.Kind := 'text';
    Req.Text := memPaste.Text;
    Req.Title := 'Pasted text';
  end else if cboSourceType.ItemIndex = 2 then begin
    Req.Kind := 'url';
    Req.Locator := Trim(edtUrl.Text);
    Req.Text := '';
    Req.Depth := seDepth.Value;
    if Req.Depth < 0 then Req.Depth := 0;
    if Req.Depth > 2 then Req.Depth := 2;
  end else if cboSourceType.ItemIndex = 3 then begin
    Dlg := TOpenDialog.Create(nil);
    try
      Dlg.Filter := 'PDF (*.pdf)|*.pdf';
      if not Dlg.Execute then
        Exit;
      FullPath := ExpandFileName(Dlg.FileName);
      RootNorm := IncludeTrailingPathDelimiter(ExpandFileName(FWorkspaceRoot));
      if (Length(FullPath) >= Length(RootNorm)) and
         SameText(Copy(FullPath, 1, Length(RootNorm)), RootNorm) then
        Loc := NormalizeLocator(ExtractRelativePath(RootNorm, FullPath))
      else
        Loc := NormalizeLocator(FullPath);
      Req.Kind := 'pdf';
      Req.Locator := Loc;
    finally
      Dlg.Free;
    end;
  end else if cboSourceType.ItemIndex = 4 then begin
    Req.Kind := 'confluence';
    Req.Locator := Trim(edtConfPage.Text);
    Req.BaseUrl := Trim(edtConfBase.Text);
    Req.Email := '';
    Req.Token := edtConfToken.Text;
    Req.Text := '';
  end else
    Exit;
  StartIndexWorker(False, Req, nil);
end;

procedure TKnowledgeBaseConfigForm.btnRemoveClick(Sender: TObject);
var
  Idx: Integer;
  Store: IKnowledgeStore;
  Kind, SourceId: string;
begin
  Idx := SelectedSourceIndex;
  if (Idx < 0) or FRunning then
    Exit;
  if LcaMessageDlg('Workspace Knowledge Base', 'Remove this knowledge source?',
    mtConfirmation, [mbYes, mbNo], FTheme) <> mrYes then
    Exit;
  try
    Kind := FSourceKinds[Idx];
    SourceId := FSourceIds[Idx];
    Store := TAppDatabase.KnowledgeStore(FWorkspaceId);
    Store.DeleteSource(SourceId);
    if SameText(Kind, 'confluence') then
      TAppDatabase.GlobalSettings.DeleteKey('confluence.token.' + SourceId);
    lblLastError.Caption := '';
    RefreshSources;
    UpdateActionButtons;
  except
    on E: Exception do
      lblLastError.Caption := E.Message;
  end;
end;

procedure TKnowledgeBaseConfigForm.btnDisableClick(Sender: TObject);
var
  Idx: Integer;
  Store: IKnowledgeStore;
begin
  Idx := SelectedSourceIndex;
  if (Idx < 0) or FRunning then
    Exit;
  try
    Store := TAppDatabase.KnowledgeStore(FWorkspaceId);
    Store.HideSource(FSourceIds[Idx]);
    lblLastError.Caption := '';
    RefreshSources;
    UpdateActionButtons;
  except
    on E: Exception do
      lblLastError.Caption := E.Message;
  end;
end;

procedure TKnowledgeBaseConfigForm.btnReindexClick(Sender: TObject);
var
  Idx: Integer;
  Kind, Uri, SourceId: string;
  Req: TIngestRequest;
  DocIds, Titles, Locs: TStringList;
  ConfigJson, StoredKey, Token: string;
  J: TJSONData;
  O: TJSONObject;
  Parser: TJSONParser;
begin
  Idx := SelectedSourceIndex;
  if (Idx < 0) or FRunning then
    Exit;
  Kind := FSourceKinds[Idx];
  Uri := FSourceUris[Idx];
  SourceId := FSourceIds[Idx];
  if SameText(Kind, 'file') then begin
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := FWorkspaceRoot;
    Req.Kind := 'file';
    Req.Locator := Uri;
    StartIndexWorker(False, Req, nil);
  end else if SameText(Kind, 'text') then begin
    DocIds := TStringList.Create;
    Titles := TStringList.Create;
    Locs := TStringList.Create;
    try
      TAppDatabase.KnowledgeStore(FWorkspaceId).ListDocuments(SourceId, DocIds,
        Titles, Locs);
      if DocIds.Count = 0 then begin
        lblLastError.Caption := 'No documents in this source.';
        Exit;
      end;
      FillChar(Req, SizeOf(Req), 0);
      StartIndexWorker(True, Req, DocIds);
    finally
      Titles.Free;
      Locs.Free;
      DocIds.Free;
    end;
  end else if SameText(Kind, 'url') then begin
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := FWorkspaceRoot;
    Req.Kind := 'url';
    Req.Locator := Uri;
    Req.Depth := 0;
    StartIndexWorker(False, Req, nil);
  end else if SameText(Kind, 'pdf') then begin
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := FWorkspaceRoot;
    Req.Kind := 'pdf';
    Req.Locator := Uri;
    StartIndexWorker(False, Req, nil);
  end else if SameText(Kind, 'confluence') then begin
    if not TAppDatabase.KnowledgeStore(FWorkspaceId).GetSourceConfig(SourceId, ConfigJson) then begin
      lblLastError.Caption := 'Confluence source config is missing.';
      Exit;
    end;
    Parser := TJSONParser.Create(ConfigJson);
    try
      J := Parser.Parse;
      if not (J is TJSONObject) then begin
        lblLastError.Caption := 'Confluence source config is invalid.';
        Exit;
      end;
      O := TJSONObject(J);
      FillChar(Req, SizeOf(Req), 0);
      Req.WorkspaceRoot := FWorkspaceRoot;
      Req.Kind := 'confluence';
      Req.BaseUrl := O.Get('baseUrl', '');
      Req.Email := O.Get('email', '');
      Req.Locator := Uri;
      J.Free;
    finally
      Parser.Free;
    end;
  if not TAppDatabase.GlobalSettings.TryGet('confluence.token.' + SourceId, StoredKey) then begin
      lblLastError.Caption := 'Confluence token is missing.';
      Exit;
    end;
    Token := DecryptSecret(StoredKey);
    Req.Token := Token;
    StartIndexWorker(False, Req, nil);
  end;
end;

procedure TKnowledgeBaseConfigForm.btnCancelClick(Sender: TObject);
var
  JobId: string;
begin
  if not FRunning then
    Exit;
  JobId := FJobId;
  if (JobId = '') and (FIndexThread is TKnowledgeIndexThread) then
    JobId := TKnowledgeIndexThread(FIndexThread).JobId;
  if JobId <> '' then
    CreateKnowledgeIngest.RequestCancel(FWorkspaceId, JobId);
  if FIndexThread is TKnowledgeIndexThread then
    TKnowledgeIndexThread(FIndexThread).RequestCancelEmbed;
end;

procedure TKnowledgeBaseConfigForm.btnCloseClick(Sender: TObject);
begin
  StopWorkerAndWait;
  Close;
end;

end.