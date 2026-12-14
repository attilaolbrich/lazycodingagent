program test_knowledge_search;

{$mode objfpc}{$H+}

uses
  SysUtils, uAppDatabase, uRepositoryInterfaces, uEmbeddingProvider,
  uSqliteKnowledgeSchemaProbe;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-searchdb-' +
    IntToStr(GetProcessID);
end;

function WorkspaceDbPath(const AWsId: string): string;
begin
  Result := TAppDatabase.ConfigRoot + 'workspaces' + PathDelim + AWsId + PathDelim +
    'workspace.db';
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

procedure StoreDeterministicEmbedding(Store: IKnowledgeStore;
  Provider: IEmbeddingProvider; const AChunkId, AText: string);
var
  Vec: TEmbeddingVector;
  Err: string;
  Blob: TEmbeddingBlob;
begin
  if not Provider.Embed(AText, Vec, Err) then
    Fail('Embed failed: ' + Err);
  SetLength(Blob, Length(Vec) * SizeOf(Single));
  if Length(Vec) > 0 then
    Move(Vec[0], Blob[0], Length(Blob));
  Store.UpsertEmbedding(AChunkId, Provider.ModelId, Provider.Dimension, 1, Blob);
end;

procedure StoreVectorEmbedding(Store: IKnowledgeStore; Provider: IEmbeddingProvider;
  const AChunkId: string; const AVec: TEmbeddingVector);
var
  Blob: TEmbeddingBlob;
begin
  SetLength(Blob, Length(AVec) * SizeOf(Single));
  if Length(AVec) > 0 then
    Move(AVec[0], Blob[0], Length(Blob));
  Store.UpsertEmbedding(AChunkId, Provider.ModelId, Provider.Dimension, 1, Blob);
end;

procedure UpsertChunkRow(Store: IKnowledgeStore; const AId, ADocId: string;
  AIndex: Integer; const AText, AHash: string);
var
  Row: TKnowledgeChunkRow;
begin
  Row.Id := AId;
  Row.DocumentId := ADocId;
  Row.ChunkIndex := AIndex;
  Row.Text := AText;
  Row.LocDetail := '';
  Row.ContentHash := AHash;
  Store.UpsertChunk(Row);
end;

procedure SeedBaseCorpus(Store: IKnowledgeStore; Provider: IEmbeddingProvider);
begin
  Store.BeginWrite;
  try
    Store.UpsertSource('srcA', 'file', 'a.md', '{}');
    Store.UpsertSource('srcB', 'file', 'b.md', '{}');
    Store.UpsertDocument('docA', 'srcA', 'Title A', 'a.md', 'hashA');
    Store.UpsertDocument('docB', 'srcB', 'Title B', 'b.md', 'hashB');
    UpsertChunkRow(Store, 'cHabitat', 'docA', 0, 'zebra habitat', 'h-habitat');
    UpsertChunkRow(Store, 'cBare', 'docA', 1, 'zebra', 'h-bare');
    UpsertChunkRow(Store, 'cCross', 'docB', 0, 'zebra crossing', 'h-cross');
    UpsertChunkRow(Store, 'cBoats', 'docB', 1, 'unrelated boats', 'h-boats');
    Store.CommitWrite;
  except
    Store.RollbackWrite;
    raise;
  end;
  StoreDeterministicEmbedding(Store, Provider, 'cHabitat', 'zebra habitat');
  StoreDeterministicEmbedding(Store, Provider, 'cCross', 'zebra crossing');
  StoreDeterministicEmbedding(Store, Provider, 'cBoats', 'unrelated boats');
end;

procedure SeedDedupeFixture(Store: IKnowledgeStore; Provider: IEmbeddingProvider);
var
  QueryVec, BVec: TEmbeddingVector;
  Err: string;
  I: Integer;
  Id: string;
begin
  for I := 1 to 3 do begin
    Id := 'cA' + IntToStr(I);
    UpsertChunkRow(Store, Id, 'docA', I + 1, 'zebra ' + Id, 'h-' + Id);
  end;
  UpsertChunkRow(Store, 'cBextra', 'docB', 2, 'zebra other', 'h-bextra');
  if not Provider.Embed('zebra', QueryVec, Err) then
    Fail('Query embed failed');
  for I := 1 to 3 do
    StoreVectorEmbedding(Store, Provider, 'cA' + IntToStr(I), QueryVec);
  SetLength(BVec, Provider.Dimension);
  FillChar(BVec[0], Length(BVec) * SizeOf(Single), 0);
  BVec[0] := 1.0;
  StoreVectorEmbedding(Store, Provider, 'cBextra', BVec);
end;

function HitHasSource(const AHits: TKnowledgeHits; const ASrc: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(AHits) do
    if AHits[I].SourceId = ASrc then
      Exit(True);
  Result := False;
end;

function CountSource(const AHits: TKnowledgeHits; const ASrc: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(AHits) do
    if AHits[I].SourceId = ASrc then
      Inc(Result);
end;

procedure TestKnowledgeSearch;
const
  WsId = 'test-ws-search';
var
  Store: IKnowledgeStore;
  Index: IKnowledgeIndexRepository;
  Provider: IEmbeddingProvider;
  Hits: TKnowledgeHits;
  Err: string;
  DbPath: string;
  ChunkCountAfterDedupe, ChunkCountAfterHostile, I: Integer;
  H: TKnowledgeHit;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Store := TAppDatabase.KnowledgeStore(WsId);
    Index := TAppDatabase.KnowledgeIndex(WsId);
    Provider := CreateDeterministicEmbedding;
    SeedBaseCorpus(Store, Provider);

    DbPath := WorkspaceDbPath(WsId);
    Index.Search('zebra', Provider, 1, False, Hits, Err);
    if Err <> '' then
      Fail('Search error: ' + Err);
    if Length(Hits) <> 1 then
      Fail(Format('Expected 1 hit, got %d', [Length(Hits)]));
    H := Hits[0];
    if Pos('zebra', LowerCase(H.Excerpt)) = 0 then
      Fail('Excerpt should contain zebra');
    if (H.ChunkId <> 'cHabitat') and (H.ChunkId <> 'cCross') then
      Fail('Unexpected top chunk: ' + H.ChunkId);
    if (H.ChunkId = 'cBare') or (H.ChunkId = 'cBoats') then
      Fail('Wrong chunk ranked first');
    if (H.SourceId = '') or (H.Title = '') or (H.Loc = '') or (H.ContentHash = '') then
      Fail('Citation fields missing');

    Index.Search('zebra', Provider, 8, False, Hits, Err);
    for I := 0 to High(Hits) do
      if Hits[I].ChunkId = 'cBare' then
        Fail('cBare must not appear without embedding');
      if Pos('boats', LowerCase(Hits[I].Excerpt)) > 0 then
        if Hits[I].ChunkId = 'cBoats' then { ok if ranked low } ;

    SeedDedupeFixture(Store, Provider);
    ChunkCountAfterDedupe := ProbeCountRows(DbPath, 'chunks');
    if ChunkCountAfterDedupe <> 8 then
      Fail(Format('Expected 8 chunks after dedupe seed, got %d', [ChunkCountAfterDedupe]));
    Index.Search('zebra', Provider, 3, True, Hits, Err);
    if Err <> '' then
      Fail('Dedupe search error: ' + Err);
    if Length(Hits) > 3 then
      Fail('Too many hits');
    if CountSource(Hits, 'srcA') > 2 then
      Fail('Dedupe: more than 2 hits from srcA');
    if not HitHasSource(Hits, 'srcB') then
      Fail('Expected at least one srcB hit after dedupe');

    Index.Search(#39#39#39' OR 1=1', Provider, 8, False, Hits, Err);
    if Pos('1=1', Err) > 0 then
      Fail('Error must not echo injection');
    for I := 0 to High(Hits) do
      if (Hits[I].ChunkId = '') then
        Fail('Invalid hit row');
    ChunkCountAfterHostile := ProbeCountRows(DbPath, 'chunks');
    if ChunkCountAfterHostile <> ChunkCountAfterDedupe then
      Fail('Hostile query changed chunk count');

  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

begin
  TestKnowledgeSearch;
  WriteLn('Knowledge search tests passed.');
end.