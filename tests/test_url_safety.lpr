program test_url_safety;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uKnowledgeIngest,
  uUrlSafety, uKnowledgeUrlIngest;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-urlsafe-' +
    IntToStr(GetProcessID);
end;

function TempWorkspaceRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-urlws-' +
    IntToStr(GetProcessID);
  ForceDirectories(Result);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

type
  TStubResolver = class
  private
    FProgrammed: string;
    FResolveCalled: Boolean;
  public
    constructor Create(const AProgrammed: string);
    function Resolve(const AHost: string): string;
    property ResolveCalled: Boolean read FResolveCalled;
  end;

constructor TStubResolver.Create(const AProgrammed: string);
begin
  inherited Create;
  FProgrammed := AProgrammed;
  FResolveCalled := False;
end;

function TStubResolver.Resolve(const AHost: string): string;
begin
  FResolveCalled := True;
  Result := FProgrammed;
end;

function CheckUrlSafe(const AUrl: string; AStub: TStubResolver; AExpect: Boolean;
  AExpectResolve: Boolean): Boolean;
var
  Reason: string;
  R: TResolveProc;
begin
  Result := False;
  if AStub <> nil then
    R := @AStub.Resolve
  else
    R := nil;
  if UrlIsSafe(AUrl, R, Reason) <> AExpect then
    Exit;
  if AExpect then
  begin
    if Reason <> '' then
      Exit;
  end
  else if Reason <> 'blocked address' then
    Exit;
  if (AStub <> nil) and (AStub.ResolveCalled <> AExpectResolve) then
    Exit;
  Result := True;
end;

procedure TestUrlSafetyCases;
var
  Stub: TStubResolver;
begin
  if not CheckUrlSafe('http://127.0.0.1/x', nil, False, False) then
    Fail('127.0.0.1 should be blocked without resolver');
  if not CheckUrlSafe('http://169.254.169.254/', nil, False, False) then
    Fail('169.254.169.254 should be blocked');
  if not CheckUrlSafe('http://10.1.2.3/', nil, False, False) then
    Fail('10.1.2.3 should be blocked');
  if not CheckUrlSafe('http://192.168.0.5/', nil, False, False) then
    Fail('192.168.0.5 should be blocked');
  if not CheckUrlSafe('file:///etc/passwd', nil, False, False) then
    Fail('file:// should be blocked');

  Stub := TStubResolver.Create('93.184.216.34');
  try
    if not CheckUrlSafe('http://example.test/a', Stub, True, True) then
      Fail('example.test with public IP should be allowed');
  finally
    Stub.Free;
  end;

  Stub := TStubResolver.Create('10.0.0.1');
  try
    if not CheckUrlSafe('http://public.example/', Stub, False, True) then
      Fail('public.example resolving to 10.0.0.1 should be blocked');
  finally
    Stub.Free;
  end;
end;

type
  TFakeHttpGet = class(TInterfacedObject, IHttpGet)
  private
    FBlockedCalls: Integer;
  public
    constructor Create;
    function Get(const AUrl: string; out ABody, AContentType, AError: string;
      out AStatus: Integer): Boolean;
    property BlockedCalls: Integer read FBlockedCalls;
  end;

constructor TFakeHttpGet.Create;
begin
  inherited Create;
  FBlockedCalls := 0;
end;

function TFakeHttpGet.Get(const AUrl: string; out ABody, AContentType, AError: string;
  out AStatus: Integer): Boolean;
begin
  if Pos('127.0.0.1', AUrl) > 0 then
    Inc(FBlockedCalls);
  if SameText(AUrl, 'http://example.test/a') then
  begin
    ABody := '<html><body>UniqueUrlToken <a href="http://127.0.0.1/secret">hidden</a></body></html>';
    AContentType := 'text/html';
    AStatus := 200;
    AError := '';
    Exit(True);
  end;
  ABody := '';
  AContentType := '';
  AStatus := 0;
  AError := 'unexpected url';
  Result := False;
end;

function StoreChunkContains(const Store: IKnowledgeStore; const AToken: string): Boolean;
var
  Ids, Kinds, Uris, DocIds, Titles, Locs: TStringList;
  I, J: Integer;
  Chunks: TKnowledgeChunkRows;
begin
  Result := False;
  Ids := TStringList.Create;
  Kinds := TStringList.Create;
  Uris := TStringList.Create;
  DocIds := TStringList.Create;
  Titles := TStringList.Create;
  Locs := TStringList.Create;
  try
    Store.ListSources(Ids, Kinds, Uris);
    for I := 0 to Ids.Count - 1 do begin
      DocIds.Clear;
      Titles.Clear;
      Locs.Clear;
      Store.ListDocuments(Ids[I], DocIds, Titles, Locs);
      for J := 0 to DocIds.Count - 1 do begin
        Store.ListChunks(DocIds[J], Chunks);
        if (Length(Chunks) > 0) and (Pos(AToken, Chunks[0].Text) > 0) then
          Exit(True);
      end;
    end;
  finally
    Ids.Free;
    Kinds.Free;
    Uris.Free;
    DocIds.Free;
    Titles.Free;
    Locs.Free;
  end;
end;

function SourceKindIsUrl(const Store: IKnowledgeStore; const AStartUrl: string): Boolean;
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
    for I := 0 to Ids.Count - 1 do begin
      if SameText(Kinds[I], 'url') and SameText(Uris[I], AStartUrl) then
        Exit(True);
    end;
  finally
    Ids.Free;
    Kinds.Free;
    Uris.Free;
  end;
end;

procedure TestUrlIngestWithFakeFetcher;
const
  WsId = 'test-ws-url';
var
  WsRoot: string;
  Fake: TFakeHttpGet;
  Stub: TStubResolver;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  Resolve: TResolveProc;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  ForceDirectories(WsRoot);

  Fake := TFakeHttpGet.Create;
  Stub := TStubResolver.Create('93.184.216.34');
  try
    Resolve := @Stub.Resolve;
    Ingest := CreateLocalKnowledgeIngestWithFetcher(Fake, Resolve);
    TAppDatabase.OpenWorkspace(WsId);
    try
      Store := TAppDatabase.KnowledgeStore(WsId);
      FillChar(Req, SizeOf(Req), 0);
      Req.WorkspaceRoot := WsRoot;
      Req.Kind := 'url';
      Req.Locator := 'http://example.test/a';
      Req.Depth := 1;
      JobId := Ingest.Start(WsId, Req);
      if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'done') then
        Fail('URL ingest job expected done');
      if Fake.BlockedCalls <> 0 then
        Fail('Fake fetcher must not call 127.0.0.1');
      if not StoreChunkContains(Store, 'UniqueUrlToken') then
        Fail('Chunk should contain UniqueUrlToken');
      if not SourceKindIsUrl(Store, 'http://example.test/a') then
        Fail('Source kind should be url');
    finally
      TAppDatabase.CloseWorkspace(WsId);
    end;
  finally
    Stub.Free;
  end;
end;

begin
  TestUrlSafetyCases;
  TestUrlIngestWithFakeFetcher;
  WriteLn('URL safety tests passed.');
end.