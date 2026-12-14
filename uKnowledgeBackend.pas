unit uKnowledgeBackend;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uRepositoryInterfaces;

function CreateKnowledgeBackend: IKnowledgeBackend;
function FormatExcerptsForPrompt(const AHits: TKnowledgeExcerpts): string;

implementation

uses
  uAppDatabase, uEmbeddingProvider;

type
  TLocalKnowledgeBackend = class(TInterfacedObject, IKnowledgeBackend)
  public
    procedure Search(const AWorkspaceId, AQuery: string; ATopK: Integer;
      out AHits: TKnowledgeExcerpts; out AError: string);
    function GetDocumentText(const AWorkspaceId, ADocumentId: string;
      out AText, ATitle, ALoc, AError: string): Boolean;
    procedure ListSources(const AWorkspaceId: string; out AIds, AKinds, AUris: TStringList);
  end;

function CreateKnowledgeBackend: IKnowledgeBackend;
begin
  Result := TLocalKnowledgeBackend.Create;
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