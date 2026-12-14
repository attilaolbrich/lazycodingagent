program test_confluence_ingest;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, sha1, uAppDatabase, uRepositoryInterfaces, uKnowledgeIngest,
  uConfluenceIngest, uUrlSafety, uKnowledgeUrlIngest, uSecurityManager,
  uSqliteKnowledgeSchemaProbe;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-confdb-' +
    IntToStr(GetProcessID);
end;

function TempWorkspaceRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-confws-' +
    IntToStr(GetProcessID);
  ForceDirectories(Result);
end;

function WorkspaceDbPath(const AWsId: string): string;
begin
  Result := TAppDatabase.ConfigRoot + 'workspaces' + PathDelim + AWsId + PathDelim +
    'workspace.db';
end;

function ConfSourceId(const Base, PageId: string): string;
var
  D: TSHA1Digest;
  H: string;
begin
  D := SHA1String(UTF8Encode(Base + #1 + PageId));
  H := 'sha1:' + LowerCase(string(SHA1Print(D)));
  Result := 'conf_' + Copy(H, 6, MaxInt);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

type
  TTreeFakeApi = class(TInterfacedObject, IConfluenceApi)
  private
    FGetPageCalls: Integer;
  public
    constructor Create;
    function GetPage(const APageId: string; out APage: TConfluencePage;
      out AError: string): Boolean;
    function ListChildren(const APageId: string; out AIds: TStringArray;
      out AError: string): Boolean;
    property GetPageCalls: Integer read FGetPageCalls;
  end;

  TFailFakeApi = class(TInterfacedObject, IConfluenceApi)
  private
    FToken: string;
  public
    constructor Create(const AToken: string);
    function GetPage(const APageId: string; out APage: TConfluencePage;
      out AError: string): Boolean;
    function ListChildren(const APageId: string; out AIds: TStringArray;
      out AError: string): Boolean;
  end;

  TCounterFakeApi = class(TInterfacedObject, IConfluenceApi)
  private
    FGetPageCalls: Integer;
  public
    constructor Create;
    function GetPage(const APageId: string; out APage: TConfluencePage;
      out AError: string): Boolean;
    function ListChildren(const APageId: string; out AIds: TStringArray;
      out AError: string): Boolean;
    property GetPageCalls: Integer read FGetPageCalls;
  end;

  TCapFakeApi = class(TInterfacedObject, IConfluenceApi)
  private
    FGetPageCalls: Integer;
  public
    constructor Create;
    function GetPage(const APageId: string; out APage: TConfluencePage;
      out AError: string): Boolean;
    function ListChildren(const APageId: string; out AIds: TStringArray;
      out AError: string): Boolean;
    property GetPageCalls: Integer read FGetPageCalls;
  end;

  TStubResolver = class
  public
    function Resolve(const AHost: string): string;
  end;

constructor TTreeFakeApi.Create;
begin
  inherited Create;
  FGetPageCalls := 0;
end;

function TTreeFakeApi.GetPage(const APageId: string; out APage: TConfluencePage;
  out AError: string): Boolean;
begin
  Inc(FGetPageCalls);
  FillChar(APage, SizeOf(APage), 0);
  AError := '';
  if SameText(APageId, 'p1') then begin
    APage.Id := 'p1';
    APage.Title := 'Parent';
    APage.ParentId := '';
    APage.BodyText := StripHtmlToText('<p>ConfTokenAlpha</p>');
    Exit(True);
  end;
  if SameText(APageId, 'p2') then begin
    APage.Id := 'p2';
    APage.Title := 'Child';
    APage.ParentId := 'p1';
    APage.BodyText := 'ConfTokenAlpha';
    Exit(True);
  end;
  if SameText(APageId, 'p3') then begin
    APage.Id := 'p3';
    APage.Title := 'Leaf';
    APage.ParentId := 'p2';
    APage.BodyText := 'ConfTokenAlpha';
    Exit(True);
  end;
  AError := 'missing page';
  Result := False;
end;

function TTreeFakeApi.ListChildren(const APageId: string; out AIds: TStringArray;
  out AError: string): Boolean;
begin
  SetLength(AIds, 0);
  AError := '';
  if SameText(APageId, 'p1') then begin
    SetLength(AIds, 1);
    AIds[0] := 'p2';
  end else if SameText(APageId, 'p2') then begin
    SetLength(AIds, 1);
    AIds[0] := 'p3';
  end;
  Result := True;
end;

constructor TFailFakeApi.Create(const AToken: string);
begin
  inherited Create;
  FToken := AToken;
end;

function TFailFakeApi.GetPage(const APageId: string; out APage: TConfluencePage;
  out AError: string): Boolean;
begin
  FillChar(APage, SizeOf(APage), 0);
  if FToken <> '' then ; // token must not appear in errors
  AError := 'Confluence request failed';
  Result := False;
end;

function TFailFakeApi.ListChildren(const APageId: string; out AIds: TStringArray;
  out AError: string): Boolean;
begin
  SetLength(AIds, 0);
  AError := '';
  Result := True;
end;

constructor TCounterFakeApi.Create;
begin
  inherited Create;
  FGetPageCalls := 0;
end;

function TCounterFakeApi.GetPage(const APageId: string; out APage: TConfluencePage;
  out AError: string): Boolean;
begin
  Inc(FGetPageCalls);
  AError := 'should not be called';
  Result := False;
end;

function TCounterFakeApi.ListChildren(const APageId: string; out AIds: TStringArray;
  out AError: string): Boolean;
begin
  SetLength(AIds, 0);
  Result := True;
end;

constructor TCapFakeApi.Create;
begin
  inherited Create;
  FGetPageCalls := 0;
end;

function TCapFakeApi.GetPage(const APageId: string; out APage: TConfluencePage;
  out AError: string): Boolean;
begin
  Inc(FGetPageCalls);
  FillChar(APage, SizeOf(APage), 0);
  AError := '';
  APage.Id := APageId;
  APage.Title := APageId;
  APage.BodyText := 'CapBodyToken';
  Result := True;
end;

function TCapFakeApi.ListChildren(const APageId: string; out AIds: TStringArray;
  out AError: string): Boolean;
var
  I: Integer;
begin
  SetLength(AIds, 0);
  AError := '';
  if SameText(APageId, 'root') then begin
    SetLength(AIds, 60);
    for I := 0 to 59 do
      AIds[I] := 'c' + IntToStr(I + 1);
  end;
  Result := True;
end;

function TStubResolver.Resolve(const AHost: string): string;
begin
  if SameText(AHost, 'example.test') then
    Result := '93.184.216.34'
  else
    Result := '93.184.216.34';
end;

function ChunkContainsToken(const Store: IKnowledgeStore; const ASourceId,
  AToken: string): Boolean;
var
  DocIds, Titles, Locs: TStringList;
  J: Integer;
  Chunks: TKnowledgeChunkRows;
begin
  Result := False;
  DocIds := TStringList.Create;
  Titles := TStringList.Create;
  Locs := TStringList.Create;
  try
    Store.ListDocuments(ASourceId, DocIds, Titles, Locs);
    for J := 0 to DocIds.Count - 1 do begin
      Store.ListChunks(DocIds[J], Chunks);
      if (Length(Chunks) > 0) and (Pos(AToken, Chunks[0].Text) > 0) then
        Exit(True);
    end;
  finally
    DocIds.Free;
    Titles.Free;
    Locs.Free;
  end;
end;

function LocExists(const Store: IKnowledgeStore; const ASourceId, ALoc: string): Boolean;
var
  DocIds, Titles, Locs: TStringList;
  I: Integer;
begin
  Result := False;
  DocIds := TStringList.Create;
  Titles := TStringList.Create;
  Locs := TStringList.Create;
  try
    Store.ListDocuments(ASourceId, DocIds, Titles, Locs);
    for I := 0 to Locs.Count - 1 do
      if SameText(Locs[I], ALoc) then
        Exit(True);
  finally
    DocIds.Free;
    Titles.Free;
    Locs.Free;
  end;
end;

function TitleForLoc(const Store: IKnowledgeStore; const ASourceId, ALoc: string): string;
var
  DocIds, Titles, Locs: TStringList;
  I: Integer;
begin
  Result := '';
  DocIds := TStringList.Create;
  Titles := TStringList.Create;
  Locs := TStringList.Create;
  try
    Store.ListDocuments(ASourceId, DocIds, Titles, Locs);
    for I := 0 to Locs.Count - 1 do
      if SameText(Locs[I], ALoc) then
        Exit(Titles[I]);
  finally
    DocIds.Free;
    Titles.Free;
    Locs.Free;
  end;
end;

function SourceListed(const Store: IKnowledgeStore; const ASourceId: string): Boolean;
var
  Ids, Kinds, Uris: TStringList;
  I: Integer;
begin
  Result := False;
  Ids := TStringList.Create;
  Kinds := TStringList.Create;
  Uris := TStringList.Create;
  try
    Store.ListSources(Ids, Kinds, Uris);
    for I := 0 to Ids.Count - 1 do
      if SameText(Ids[I], ASourceId) then
        Exit(True);
  finally
    Ids.Free;
    Kinds.Free;
    Uris.Free;
  end;
end;

procedure TestTreeIngest;
const
  WsId = 'test-ws-conf-tree';
var
  WsRoot, Base, PageId, SourceId, ConfigJson, Stored, JobId: string;
  Ingest: IKnowledgeIngest;
  Fake: TTreeFakeApi;
  Req: TIngestRequest;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  ChildTitle, LeafTitle: string;
  Stub: TStubResolver;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Base := 'https://example.test/wiki';
  PageId := 'p1';
  SourceId := ConfSourceId(Base, PageId);

  TAppDatabase.OpenWorkspace(WsId);
  try
    Fake := TTreeFakeApi.Create;
    Stub := TStubResolver.Create;
    try
    Ingest := CreateLocalKnowledgeIngestWithConfluence(Fake, @Stub.Resolve);
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'confluence';
    Req.BaseUrl := Base;
    Req.Locator := PageId;
    Req.Token := 'super-secret-token';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'done') then
      Fail('Confluence ingest expected done, got ' + Job.Status + ' err=' + Job.ErrorMessage);
    if Job.SourceId <> SourceId then
      Fail('SourceId mismatch');

    Store := TAppDatabase.KnowledgeStore(WsId);
    if not ChunkContainsToken(Store, SourceId, 'ConfTokenAlpha') then
      Fail('Chunk should contain ConfTokenAlpha');
    if not LocExists(Store, SourceId, 'confluence:p1') then
      Fail('missing confluence:p1');
    if not LocExists(Store, SourceId, 'confluence:p2') then
      Fail('missing confluence:p2');
    if not LocExists(Store, SourceId, 'confluence:p3') then
      Fail('missing confluence:p3');

    ChildTitle := TitleForLoc(Store, SourceId, 'confluence:p2');
    if ChildTitle <> 'Parent / Child' then
      Fail('Child title expected Parent / Child, got ' + ChildTitle);
    LeafTitle := TitleForLoc(Store, SourceId, 'confluence:p3');
    if LeafTitle <> 'Parent / Child / Leaf' then
      Fail('Leaf title expected Parent / Child / Leaf, got ' + LeafTitle);

    if not Store.GetSourceConfig(SourceId, ConfigJson) then
      Fail('GetSourceConfig failed');
    if Pos('example.test', ConfigJson) = 0 then
      Fail('config_json should contain example.test');
    if Pos('super-secret-token', ConfigJson) > 0 then
      Fail('token leaked into config_json');

    if not TAppDatabase.GlobalSettings.TryGet('confluence.token.' + SourceId, Stored) then
      Fail('token key missing');
    if not IsEncryptedSecretBlob(Stored) then
      Fail('token should be encrypted blob');
    if Pos('lca-sec:v2:', Stored) = 0 then
      Fail('token blob missing lca-sec:v2:');
    finally
      Stub.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestFailWithoutTokenInError;
const
  WsId = 'test-ws-conf-fail';
var
  WsRoot, JobId: string;
  Ingest: IKnowledgeIngest;
  Fake: TFailFakeApi;
  Req: TIngestRequest;
  Job: TIngestJobRow;
  Stub: TStubResolver;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Fake := TFailFakeApi.Create('super-secret-token');
    Stub := TStubResolver.Create;
    try
    Ingest := CreateLocalKnowledgeIngestWithConfluence(Fake, @Stub.Resolve);
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'confluence';
    Req.BaseUrl := 'https://example.test/wiki';
    Req.Locator := 'p1';
    Req.Token := 'super-secret-token';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'error') then
      Fail('Expected error job');
    if Job.ErrorMessage <> 'Confluence request failed' then
      Fail('Error message mismatch: ' + Job.ErrorMessage);
    if Pos('super-secret-token', Job.ErrorMessage) > 0 then
      Fail('token leaked into job error');
    finally
      Stub.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestBlockedBaseUrl;
const
  WsId = 'test-ws-conf-blocked';
var
  WsRoot, JobId: string;
  Ingest: IKnowledgeIngest;
  Fake: TCounterFakeApi;
  Req: TIngestRequest;
  Job: TIngestJobRow;
  Stub: TStubResolver;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Fake := TCounterFakeApi.Create;
    Stub := TStubResolver.Create;
    try
    Ingest := CreateLocalKnowledgeIngestWithConfluence(Fake, @Stub.Resolve);
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'confluence';
    Req.BaseUrl := 'http://127.0.0.1/wiki';
    Req.Locator := 'p1';
    Req.Token := 'token';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'error') then
      Fail('Expected blocked error');
    if Job.ErrorMessage <> 'blocked address' then
      Fail('Expected blocked address, got ' + Job.ErrorMessage);
    if Fake.GetPageCalls <> 0 then
      Fail('GetPage should not run for blocked base URL');
    finally
      Stub.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestPageCap;
const
  WsId = 'test-ws-conf-cap';
var
  WsRoot, JobId, SourceId: string;
  Ingest: IKnowledgeIngest;
  Fake: TCapFakeApi;
  Req: TIngestRequest;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  DocIds, Titles, Locs: TStringList;
  Stub: TStubResolver;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Fake := TCapFakeApi.Create;
    Stub := TStubResolver.Create;
    try
    Ingest := CreateLocalKnowledgeIngestWithConfluence(Fake, @Stub.Resolve);
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'confluence';
    Req.BaseUrl := 'https://example.test/wiki';
    Req.Locator := 'root';
    Req.Token := '';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'done') then
      Fail('Cap ingest expected done');
    SourceId := Job.SourceId;
    if Fake.GetPageCalls > 51 then
      Fail(Format('GetPage calls expected <= 51, got %d', [Fake.GetPageCalls]));
    Store := TAppDatabase.KnowledgeStore(WsId);
    DocIds := TStringList.Create;
    Titles := TStringList.Create;
    Locs := TStringList.Create;
    try
      Store.ListDocuments(SourceId, DocIds, Titles, Locs);
      if DocIds.Count = 0 then
        Fail('Expected at least one indexed page');
      if DocIds.Count >= 60 then
        Fail('Should not index all 60 pages');
    finally
      DocIds.Free;
      Titles.Free;
      Locs.Free;
    end;
    finally
      Stub.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestHideSource;
const
  WsId = 'test-ws-conf-hide';
var
  WsRoot, Base, PageId, SourceId, JobId, DbPath: string;
  Ingest: IKnowledgeIngest;
  Fake: TTreeFakeApi;
  Req: TIngestRequest;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  Stub: TStubResolver;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Base := 'https://example.test/wiki';
  PageId := 'p1';
  SourceId := ConfSourceId(Base, PageId);
  DbPath := WorkspaceDbPath(WsId);

  TAppDatabase.OpenWorkspace(WsId);
  try
    Fake := TTreeFakeApi.Create;
    Stub := TStubResolver.Create;
    try
    Ingest := CreateLocalKnowledgeIngestWithConfluence(Fake, @Stub.Resolve);
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'confluence';
    Req.BaseUrl := Base;
    Req.Locator := PageId;
    Req.Token := 'super-secret-token';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'done') then
      Fail('Hide test ingest failed');

    Store := TAppDatabase.KnowledgeStore(WsId);
    if ProbeFtsCount(DbPath, 'ConfTokenAlpha') < 1 then
      Fail('FTS expected hits before hide');
    Store.HideSource(SourceId);
    if ProbeFtsCount(DbPath, 'ConfTokenAlpha') <> 0 then
      Fail('FTS expected 0 after hide');
    if not SourceListed(Store, SourceId) then
      Fail('Source row should remain after hide');
    finally
      Stub.Free;
    end;
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenGlobal;
  try
    TestTreeIngest;
    TestFailWithoutTokenInError;
    TestBlockedBaseUrl;
    TestPageCap;
    TestHideSource;
    WriteLn('Confluence ingest tests passed.');
  finally
    TAppDatabase.CloseGlobal;
  end;
end.