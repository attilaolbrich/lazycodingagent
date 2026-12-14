unit uEmbeddingProvider;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uRepositoryInterfaces;

type
  TEmbeddingVector = array of Single;

  IEmbeddingProvider = interface
    ['{B5E8F0A2-4D16-4F99-CE53-7FA1B2603485}']
    function ModelId: string;
    function Dimension: Integer;
    function Embed(const AText: string; out AVector: TEmbeddingVector;
      out AError: string): Boolean;
  end;

  TEmbeddingCancelFunc = function: Boolean of object;

  TDeterministicEmbedding = class(TInterfacedObject, IEmbeddingProvider)
  private
    FLastNormalized: Integer;
  protected
    procedure BuildVector(const AText: string; out AVector: TEmbeddingVector;
      out ANormalized: Integer); virtual;
  public
    function ModelId: string; virtual;
    function Dimension: Integer; virtual;
    function Embed(const AText: string; out AVector: TEmbeddingVector;
      out AError: string): Boolean; virtual;
    property LastNormalized: Integer read FLastNormalized;
  end;

procedure EmbedMissingChunks(AStore: IKnowledgeStore; AProvider: IEmbeddingProvider;
  const ADocumentId: string; ACancelled: TEmbeddingCancelFunc);

function CreateDeterministicEmbedding: IEmbeddingProvider;
function CreateHttpEmbeddingProvider(const AEndpoint, AApiKey: string;
  ATimeoutMs: Integer): IEmbeddingProvider;

type
  TKnowledgeHit = record
    SourceId: string;
    DocumentId: string;
    ChunkId: string;
    Title: string;
    Loc: string;
    Excerpt: string;
    ContentHash: string;
    Score: Single;
  end;
  TKnowledgeHits = array of TKnowledgeHit;

  IKnowledgeIndexRepository = interface
    ['{C6F901B3-5E27-40AA-DF64-80B2C3714596}']
    procedure Search(const AQuery: string; AProvider: IEmbeddingProvider;
      ATopK: Integer; ADedupeBySource: Boolean;
      out AHits: TKnowledgeHits; out AError: string);
  end;

implementation

uses
  Math, sha1;

type
  THttpEmbeddingProvider = class(TInterfacedObject, IEmbeddingProvider)
  private
    FEndpoint, FApiKey: string;
    FTimeoutMs: Integer;
  public
    constructor Create(const AEndpoint, AApiKey: string; ATimeoutMs: Integer);
    function ModelId: string;
    function Dimension: Integer;
    function Embed(const AText: string; out AVector: TEmbeddingVector;
      out AError: string): Boolean;
  end;

procedure VectorToBlob(const AVector: TEmbeddingVector; out ABlob: TEmbeddingBlob);
var
  ByteLen: Integer;
begin
  ByteLen := Length(AVector) * SizeOf(Single);
  SetLength(ABlob, ByteLen);
  if ByteLen > 0 then
    Move(AVector[0], ABlob[0], ByteLen);
end;

function NormFlagFromVector(const AVector: TEmbeddingVector): Integer;
var
  I: Integer;
  SumSq: Double;
begin
  SumSq := 0.0;
  for I := 0 to High(AVector) do
    SumSq := SumSq + Sqr(AVector[I]);
  if SumSq = 0.0 then
    Result := 0
  else
    Result := 1;
end;

function DigestByteToUnit(const ADigest: TSHA1Digest): Single;
var
  U: LongWord;
begin
  U := (LongWord(ADigest[0]) shl 24) or (LongWord(ADigest[1]) shl 16)
    or (LongWord(ADigest[2]) shl 8) or LongWord(ADigest[3]);
  Result := (U / 4294967295.0) * 2.0 - 1.0;
end;

procedure TDeterministicEmbedding.BuildVector(const AText: string;
  out AVector: TEmbeddingVector; out ANormalized: Integer);
var
  I: Integer;
  Digest: TSHA1Digest;
  SumSq, Norm: Double;
begin
  SetLength(AVector, Dimension);
  for I := 0 to Dimension - 1 do begin
    Digest := SHA1String(UTF8Encode(AText + '#' + IntToStr(I)));
    AVector[I] := DigestByteToUnit(Digest);
  end;
  SumSq := 0.0;
  for I := 0 to Dimension - 1 do
    SumSq := SumSq + Sqr(AVector[I]);
  if SumSq = 0.0 then begin
    ANormalized := 0;
    FLastNormalized := 0;
    Exit;
  end;
  Norm := Sqrt(SumSq);
  for I := 0 to Dimension - 1 do
    AVector[I] := AVector[I] / Norm;
  ANormalized := 1;
  FLastNormalized := 1;
end;

function TDeterministicEmbedding.ModelId: string;
begin
  Result := 'deterministic-v1';
end;

function TDeterministicEmbedding.Dimension: Integer;
begin
  Result := 8;
end;

function TDeterministicEmbedding.Embed(const AText: string; out AVector: TEmbeddingVector;
  out AError: string): Boolean;
var
  Norm: Integer;
begin
  AError := '';
  BuildVector(AText, AVector, Norm);
  Result := True;
end;

function CreateDeterministicEmbedding: IEmbeddingProvider;
begin
  Result := TDeterministicEmbedding.Create;
end;

constructor THttpEmbeddingProvider.Create(const AEndpoint, AApiKey: string;
  ATimeoutMs: Integer);
begin
  inherited Create;
  FEndpoint := AEndpoint;
  FApiKey := AApiKey;
  FTimeoutMs := ATimeoutMs;
end;

function THttpEmbeddingProvider.ModelId: string;
begin
  Result := 'http-unconfigured';
end;

function THttpEmbeddingProvider.Dimension: Integer;
begin
  Result := 0;
end;

function THttpEmbeddingProvider.Embed(const AText: string; out AVector: TEmbeddingVector;
  out AError: string): Boolean;
begin
  SetLength(AVector, 0);
  if (Trim(FEndpoint) = '') or (Trim(FApiKey) = '') then begin
    AError := 'Embedding HTTP provider is not configured';
    Exit(False);
  end;
  AError := 'Embedding HTTP provider is not configured';
  Result := False;
end;

procedure EmbedMissingChunks(AStore: IKnowledgeStore; AProvider: IEmbeddingProvider;
  const ADocumentId: string; ACancelled: TEmbeddingCancelFunc);
var
  Chunks: TKnowledgeChunkRows;
  I, NormFlag: Integer;
  StoredModel: string;
  StoredDim, StoredNorm: Integer;
  Blob: TEmbeddingBlob;
  Vec: TEmbeddingVector;
  Err: string;
begin
  AStore.ListChunks(ADocumentId, Chunks);
  for I := 0 to High(Chunks) do begin
    if Assigned(ACancelled) and ACancelled() then
      Exit;
    if AStore.GetEmbedding(Chunks[I].Id, StoredModel, StoredDim, StoredNorm, Blob) then
      if StoredModel = AProvider.ModelId then
        Continue;
    if not AProvider.Embed(Chunks[I].Text, Vec, Err) then
      Continue;
    NormFlag := NormFlagFromVector(Vec);
    VectorToBlob(Vec, Blob);
    AStore.UpsertEmbedding(Chunks[I].Id, AProvider.ModelId, AProvider.Dimension,
      NormFlag, Blob);
  end;
end;

function CreateHttpEmbeddingProvider(const AEndpoint, AApiKey: string;
  ATimeoutMs: Integer): IEmbeddingProvider;
begin
  Result := THttpEmbeddingProvider.Create(AEndpoint, AApiKey, ATimeoutMs);
end;

end.

</think>
<｜tool▁calls▁begin｜><｜tool▁call▁begin｜>
StrReplace