unit uKnowledgeBackend;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uRepositoryInterfaces, uRemoteHttp;

function CreateKnowledgeBackend: IKnowledgeBackend;
function CreateKnowledgeBackendForTest(ALocal: IKnowledgeBackend; AHttp: IRemoteHttp): IKnowledgeBackend;
function FormatExcerptsForPrompt(const AHits: TKnowledgeExcerpts): string;
{ Untrusted evidence for the user turn only. Do not append this string
  to the trusted system prompt. }
function BuildKnowledgeEnrichment(const AWorkspaceId, AUserMessage: string;
  out AChunkIds: string): string;
function LimitExcerptsForPrompt(const AHits: TKnowledgeExcerpts;
  out AChunkIds: string): string;

implementation

uses
  uAppDatabase, uEmbeddingProvider, uUrlSafety, uRemoteKnowledgeBackend;

const
  S_REMOTE_KNOWLEDGE_DOWN = 'remote knowledge unavailable';

type
  TLocalKnowledgeBackend = class(TInterfacedObject, IKnowledgeBackend)
  public
    procedure Search(const AWorkspaceId, AQuery: string; ATopK: Integer;
      out AHits: TKnowledgeExcerpts; out AError: string);
    function GetDocumentText(const AWorkspaceId, ADocumentId: string;
      out AText, ATitle, ALoc, AError: string): Boolean;
    procedure ListSources(const AWorkspaceId: string; out AIds, AKinds, AUris: TStringList);
  end;

  TCompositeKnowledgeBackend = class(TInterfacedObject, IKnowledgeBackend)
  private
    FLocal: IKnowledgeBackend;
    FHttp: IRemoteHttp;
    function ResolveHost(const AHost: string): string;
    procedure AppendHits(var ADest: TKnowledgeExcerpts; const ASrc: TKnowledgeExcerpts);
    procedure NoteRemoteFailure(var AError: string);
  public
    constructor Create(ALocal: IKnowledgeBackend; AHttp: IRemoteHttp);
    procedure Search(const AWorkspaceId, AQuery: string; ATopK: Integer;
      out AHits: TKnowledgeExcerpts; out AError: string);
    function GetDocumentText(const AWorkspaceId, ADocumentId: string;
      out AText, ATitle, ALoc, AError: string): Boolean;
    procedure ListSources(const AWorkspaceId: string; out AIds, AKinds, AUris: TStringList);
  end;

function CreateKnowledgeBackend: IKnowledgeBackend;
begin
  Result := TCompositeKnowledgeBackend.Create(TLocalKnowledgeBackend.Create, CreateRemoteHttp);
end;

function CreateKnowledgeBackendForTest(ALocal: IKnowledgeBackend; AHttp: IRemoteHttp): IKnowledgeBackend;
begin
  if ALocal = nil then
    ALocal := TLocalKnowledgeBackend.Create;
  Result := TCompositeKnowledgeBackend.Create(ALocal, AHttp);
end;

constructor TCompositeKnowledgeBackend.Create(ALocal: IKnowledgeBackend; AHttp: IRemoteHttp);
begin
  inherited Create;
  FLocal := ALocal;
  FHttp := AHttp;
end;

function TCompositeKnowledgeBackend.ResolveHost(const AHost: string): string;
begin
  Result := OsResolveHostsComma(AHost);
end;

procedure TCompositeKnowledgeBackend.AppendHits(var ADest: TKnowledgeExcerpts;
  const ASrc: TKnowledgeExcerpts);
var
  I, N: Integer;
begin
  N := Length(ADest);
  for I := 0 to High(ASrc) do begin
    SetLength(ADest, N + 1);
    ADest[N] := ASrc[I];
    ADest[N].Untrusted := True;
    Inc(N);
  end;
end;

procedure TCompositeKnowledgeBackend.NoteRemoteFailure(var AError: string);
begin
  if Trim(AError) = '' then
    AError := S_REMOTE_KNOWLEDGE_DOWN
  else if Pos(S_REMOTE_KNOWLEDGE_DOWN, AError) = 0 then
    AError := AError + '; ' + S_REMOTE_KNOWLEDGE_DOWN;
end;

procedure TCompositeKnowledgeBackend.Search(const AWorkspaceId, AQuery: string;
  ATopK: Integer; out AHits: TKnowledgeExcerpts; out AError: string);
var
  Url, Bearer, Reason, RemoteErr: string;
  LocalHits, RemoteHits: TKnowledgeExcerpts;
  I: Integer;
begin
  AError := '';
  SetLength(AHits, 0);
  FLocal.Search(AWorkspaceId, AQuery, ATopK, LocalHits, AError);
  AHits := LocalHits;
  if not RemoteEndpointReady('remote.knowledge', Url, Bearer) then
    Exit;
  if not UrlIsSafe(Url, @ResolveHost, Reason) then begin
    NoteRemoteFailure(AError);
    Exit;
  end;
  if not RemoteKnowledgeSearch(FHttp, Url, Bearer, AWorkspaceId, AQuery, ATopK,
    RemoteHits, RemoteErr) then begin
    NoteRemoteFailure(AError);
    Exit;
  end;
  AppendHits(AHits, RemoteHits);
  for I := 0 to High(AHits) do
    AHits[I].Untrusted := True;
end;

function TCompositeKnowledgeBackend.GetDocumentText(const AWorkspaceId, ADocumentId: string;
  out AText, ATitle, ALoc, AError: string): Boolean;
begin
  Result := FLocal.GetDocumentText(AWorkspaceId, ADocumentId, AText, ATitle, ALoc, AError);
end;

procedure TCompositeKnowledgeBackend.ListSources(const AWorkspaceId: string;
  out AIds, AKinds, AUris: TStringList);
begin
  FLocal.ListSources(AWorkspaceId, AIds, AKinds, AUris);
end;

function LimitExcerptsForPrompt(const AHits: TKnowledgeExcerpts;
  out AChunkIds: string): string;
var
  I, BodyLen, N: Integer;
  Included: TKnowledgeExcerpts;
  Truncated: Boolean;
begin
  AChunkIds := '';
  Result := '';
  if Length(AHits) = 0 then
    Exit;
  SetLength(Included, 0);
  BodyLen := 0;
  Truncated := False;
  for I := 0 to High(AHits) do begin
    if Length(AHits[I].Hit.Excerpt) > 1500 then begin
      Truncated := True;
      Break;
    end;
    if BodyLen + Length(AHits[I].Hit.Excerpt) > 1500 then begin
      Truncated := True;
      Break;
    end;
    N := Length(Included);
    SetLength(Included, N + 1);
    Included[N] := AHits[I];
    Inc(BodyLen, Length(AHits[I].Hit.Excerpt));
  end;
  if Length(Included) = 0 then begin
    if Truncated then
      Result := LineEnding + '[truncated knowledge]' + LineEnding;
    Exit;
  end;
  for I := 0 to High(Included) do begin
    if AChunkIds <> '' then
      AChunkIds := AChunkIds + ',';
    AChunkIds := AChunkIds + Included[I].Hit.ChunkId;
  end;
  Result := FormatExcerptsForPrompt(Included);
  if Truncated then
    Result := Result + LineEnding + '[truncated knowledge]' + LineEnding;
end;

function BuildKnowledgeEnrichment(const AWorkspaceId, AUserMessage: string;
  out AChunkIds: string): string;
var
  Backend: IKnowledgeBackend;
  Ids, Kinds, Uris: TStringList;
  Query: string;
  Hits: TKnowledgeExcerpts;
  Err: string;
begin
  AChunkIds := '';
  Result := '';
  if (Trim(AUserMessage) = '') or (Trim(AWorkspaceId) = '') then
    Exit;
  Backend := CreateKnowledgeBackend;
  Ids := TStringList.Create;
  Kinds := TStringList.Create;
  Uris := TStringList.Create;
  try
    try
      Backend.ListSources(AWorkspaceId, Ids, Kinds, Uris);
    except
      Exit;
    end;
    if Ids.Count = 0 then
      Exit;
    Query := Copy(AUserMessage, 1, 500);
    try
      Backend.Search(AWorkspaceId, Query, 8, Hits, Err);
    except
      Exit;
    end;
    if Err <> '' then
      Exit;
    Result := LimitExcerptsForPrompt(Hits, AChunkIds);
  finally
    Ids.Free;
    Kinds.Free;
    Uris.Free;
  end;
end;

function FormatExcerptsForPrompt(const AHits: TKnowledgeExcerpts): string;
var
  I: Integer;
  Parts: TStringList;
begin
  Result := '';
  if Length(AHits) = 0 then
    Exit;
  Parts := TStringList.Create;
  try
    for I := 0 to High(AHits) do begin
      Parts.Add(Format('[untrusted knowledge excerpt id=%s source=%s]',
        [AHits[I].Hit.ChunkId, AHits[I].Hit.Loc]));
      Parts.Add(AHits[I].Hit.Excerpt);
      Parts.Add('[/untrusted knowledge excerpt]');
    end;
    Result := Parts.Text;
  finally
    Parts.Free;
  end;
end;

procedure TLocalKnowledgeBackend.Search(const AWorkspaceId, AQuery: string;
  ATopK: Integer; out AHits: TKnowledgeExcerpts; out AError: string);
var
  Index: IKnowledgeIndexRepository;
  Provider: IEmbeddingProvider;
  IndexHits: TKnowledgeHits;
  I: Integer;
begin
  AError := '';
  SetLength(AHits, 0);
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  Index := TAppDatabase.KnowledgeIndex(AWorkspaceId);
  Provider := CreateDeterministicEmbedding;
  Index.Search(AQuery, Provider, ATopK, True, IndexHits, AError);
  if AError <> '' then
    Exit;
  SetLength(AHits, Length(IndexHits));
  for I := 0 to High(IndexHits) do begin
    AHits[I].Hit := IndexHits[I];
    AHits[I].Untrusted := True;
  end;
end;

function TLocalKnowledgeBackend.GetDocumentText(const AWorkspaceId, ADocumentId: string;
  out AText, ATitle, ALoc, AError: string): Boolean;
var
  Store: IKnowledgeStore;
  Chunks: TKnowledgeChunkRows;
  Joined: string;
  I: Integer;
begin
  AText := '';
  ATitle := '';
  ALoc := '';
  AError := '';
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  Store := TAppDatabase.KnowledgeStore(AWorkspaceId);
  if not Store.FindDocument(ADocumentId, ATitle, ALoc) then begin
    AError := 'Document not found';
    Exit(False);
  end;
  Store.ListChunks(ADocumentId, Chunks);
  Joined := '';
  for I := 0 to High(Chunks) do begin
    if I > 0 then
      Joined := Joined + LineEnding + LineEnding;
    Joined := Joined + Chunks[I].Text;
  end;
  if Length(Joined) > 32000 then begin
    AText := Copy(Joined, 1, 32000);
    AError := 'truncated';
    Exit(True);
  end;
  AText := Joined;
  Result := True;
end;

procedure TLocalKnowledgeBackend.ListSources(const AWorkspaceId: string;
  out AIds, AKinds, AUris: TStringList);
var
  Store: IKnowledgeStore;
begin
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  Store := TAppDatabase.KnowledgeStore(AWorkspaceId);
  Store.ListSources(AIds, AKinds, AUris);
end;

end.