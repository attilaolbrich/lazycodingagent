program test_embeddings;

{$mode objfpc}{$H+}

uses
  SysUtils, uAppDatabase, uRepositoryInterfaces, uEmbeddingProvider;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-embeddb-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

type
  TCountingDeterministic = class(TDeterministicEmbedding)
  public
    EmbedCallCount: Integer;
    function Embed(const AText: string; out AVector: TEmbeddingVector;
      out AError: string): Boolean; override;
  end;

  TDeterministicV2 = class(TDeterministicEmbedding)
  public
    function ModelId: string; override;
    function Dimension: Integer; override;
  end;

  TCountingDeterministicV2 = class(TDeterministicV2)
  public
    EmbedCallCount: Integer;
    function Embed(const AText: string; out AVector: TEmbeddingVector;
      out AError: string): Boolean; override;
  end;

function TCountingDeterministic.Embed(const AText: string; out AVector: TEmbeddingVector;
  out AError: string): Boolean;
begin
  Inc(EmbedCallCount);
  Result := inherited Embed(AText, AVector, AError);
end;

function TDeterministicV2.ModelId: string;
begin
  Result := 'deterministic-v2';
end;

function TDeterministicV2.Dimension: Integer;
begin
  Result := 4;
end;

function TCountingDeterministicV2.Embed(const AText: string; out AVector: TEmbeddingVector;
  out AError: string): Boolean;
begin
  Inc(EmbedCallCount);
  Result := inherited Embed(AText, AVector, AError);
end;

procedure SeedDoc1(Store: IKnowledgeStore);
var
  C0, C1: TKnowledgeChunkRow;
begin
  Store.BeginWrite;
  try
    Store.UpsertSource('text', 'text', 'text', '{}');
    Store.UpsertDocument('doc1', 'text', 'Doc', 'paste:doc1', 'hash1');
    C0.Id := 'c0';
    C0.DocumentId := 'doc1';
    C0.ChunkIndex := 0;
    C0.Text := 'alpha';
    C0.LocDetail := '';
    C0.ContentHash := 'h0';
    Store.UpsertChunk(C0);
    C1 := C0;
    C1.Id := 'c1';
    C1.ChunkIndex := 1;
    C1.Text := 'beta';
    C1.ContentHash := 'h1';
    Store.UpsertChunk(C1);
    Store.CommitWrite;
  except
    Store.RollbackWrite;
    raise;
  end;
end;

procedure TestEmbeddingFlow;
const
  WsId = 'test-ws-embed';
var
  Store: IKnowledgeStore;
  ProviderObj: TCountingDeterministic;
  Provider: IEmbeddingProvider;
  V2Obj: TCountingDeterministicV2;
  V2: IEmbeddingProvider;
  Model: string;
  Dim, Norm: Integer;
  Blob: TEmbeddingBlob;
  CallsBefore: Integer;
  C2: TKnowledgeChunkRow;
  Vec: TEmbeddingVector;
  Err: string;
  Http: IEmbeddingProvider;
  Det: TDeterministicEmbedding;
  Ok: Boolean;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Store := TAppDatabase.KnowledgeStore(WsId);
    SeedDoc1(Store);

    ProviderObj := TCountingDeterministic.Create;
    Provider := ProviderObj;
    EmbedMissingChunks(Store, Provider, 'doc1', nil);
    if ProviderObj.EmbedCallCount <> 2 then
      Fail(Format('Expected 2 embed calls, got %d', [ProviderObj.EmbedCallCount]));

    if not Store.GetEmbedding('c0', Model, Dim, Norm, Blob) then
      Fail('c0 embedding missing');
    if Dim <> 8 then
      Fail('Expected dim 8');
    if Length(Blob) <> 8 * SizeOf(Single) then
      Fail('Unexpected blob length');
    if Norm <> 1 then
      Fail('Expected normalized=1');

    CallsBefore := ProviderObj.EmbedCallCount;
    EmbedMissingChunks(Store, Provider, 'doc1', nil);
    if ProviderObj.EmbedCallCount <> CallsBefore then
      Fail('Second pass should skip embed');

    C2.Id := 'c2';
    C2.DocumentId := 'doc1';
    C2.ChunkIndex := 2;
    C2.Text := 'gamma';
    C2.LocDetail := '';
    C2.ContentHash := 'h2';
    Store.UpsertChunk(C2);
    CallsBefore := ProviderObj.EmbedCallCount;
    EmbedMissingChunks(Store, Provider, 'doc1', nil);
    if ProviderObj.EmbedCallCount <> CallsBefore + 1 then
      Fail('Expected one new embed for c2');
    if not Store.GetEmbedding('c2', Model, Dim, Norm, Blob) then
      Fail('c2 embedding missing');

    V2Obj := TCountingDeterministicV2.Create;
    V2 := V2Obj;
    CallsBefore := V2Obj.EmbedCallCount;
    EmbedMissingChunks(Store, V2, 'doc1', nil);
    if V2Obj.EmbedCallCount <> 3 then
      Fail(Format('Model change expected 3 embeds, got %d', [V2Obj.EmbedCallCount]));
    if not Store.GetEmbedding('c0', Model, Dim, Norm, Blob) then
      Fail('c0 missing after v2');
    if Model <> 'deterministic-v2' then
      Fail('Model id not updated');
    if Dim <> 4 then
      Fail('Expected dim 4 after model change');
    if Length(Blob) <> 4 * SizeOf(Single) then
      Fail('Blob length should be 4 floats');

    Http := CreateHttpEmbeddingProvider('', '', 1000);
    Ok := Http.Embed('api_key=secret', Vec, Err);
    if Ok then
      Fail('HTTP stub should return false');
    if Err <> 'Embedding HTTP provider is not configured' then
      Fail('Unexpected HTTP error: ' + Err);
    if Pos('secret', Err) > 0 then
      Fail('Error must not echo secret');
    if Pos('api_key', Err) > 0 then
      Fail('Error must not echo api_key');

    Det := TDeterministicEmbedding.Create;
    if not Det.Embed('api_key=secret', Vec, Err) then
      Fail('Deterministic embed should succeed for chunk data');

  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

begin
  TestEmbeddingFlow;
  WriteLn('Embedding tests passed.');
end.