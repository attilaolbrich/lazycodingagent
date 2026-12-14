unit uSqliteKnowledgeIndex;

{$mode ObjFPC}{$H+}

interface

uses
  uRepositoryInterfaces, uEmbeddingProvider, uSqlite3Embed;

type
  TSqliteKnowledgeIndex = class(TInterfacedObject, IKnowledgeIndexRepository)
  private
    FDb: PSqlite3;
    function ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
    function SanitizeFtsMatch(const AQuery: string): string;
    function MakeExcerpt(const AText: string): string;
    procedure BlobBytesToVector(BlobPtr: Pointer; BlobLen, ADim: Integer;
      out AVector: TEmbeddingVector);
  public
    constructor Create(ADb: PSqlite3);
    procedure Search(const AQuery: string; AProvider: IEmbeddingProvider;
      ATopK: Integer; ADedupeBySource: Boolean;
      out AHits: TKnowledgeHits; out AError: string);
  end;

implementation

uses
  SysUtils, Classes, uSqliteCheck, uVectorMath;

type
  TScoredHit = record
    Hit: TKnowledgeHit;
    Score: Single;
  end;

function IsAlnum(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '0'..'9']);
end;

procedure SortScoredDescending(var AScored: array of TScoredHit);
var
  I, J, N: Integer;
  Tmp: TScoredHit;
begin
  N := Length(AScored);
  if N < 2 then Exit;
  for I := 0 to N - 2 do
    for J := I + 1 to N - 1 do
      if AScored[J].Score > AScored[I].Score then begin
        Tmp := AScored[I];
        AScored[I] := AScored[J];
        AScored[J] := Tmp;
      end;
end;

constructor TSqliteKnowledgeIndex.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteKnowledgeIndex requires an open database');
  FDb := ADb;
end;

function TSqliteKnowledgeIndex.ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
var
  P: PAnsiChar;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P <> nil then
    Result := string(P)
  else
    Result := '';
end;

function TSqliteKnowledgeIndex.SanitizeFtsMatch(const AQuery: string): string;
var
  I, Start, Count: Integer;
  Ch: Char;
  Token: string;
  Norm: string;
begin
  Norm := '';
  for I := 1 to Length(AQuery) do begin
    Ch := AQuery[I];
    if IsAlnum(Ch) then
      Norm := Norm + Ch
    else
      Norm := Norm + ' ';
  end;
  Result := '';
  Count := 0;
  Start := 1;
  Norm := Norm + ' ';
  for I := 1 to Length(Norm) do begin
    if Norm[I] = ' ' then begin
      if I > Start then begin
        Token := Copy(Norm, Start, I - Start);
        if not SameText(Token, 'AND') and not SameText(Token, 'OR') and
           not SameText(Token, 'NOT') then begin
          if Result <> '' then
            Result := Result + ' OR ';
          Result := Result + Token;
          Inc(Count);
          if Count >= 16 then Break;
        end;
      end;
      Start := I + 1;
    end;
  end;
end;

function TSqliteKnowledgeIndex.MakeExcerpt(const AText: string): string;
begin
  if Length(AText) <= 500 then
    Result := AText
  else
    Result := Copy(AText, 1, 500) + '...';
end;

procedure TSqliteKnowledgeIndex.BlobBytesToVector(BlobPtr: Pointer; BlobLen,
  ADim: Integer; out AVector: TEmbeddingVector);
var
  Tmp: TEmbeddingBlob;
begin
  SetLength(AVector, ADim);
  SetLength(Tmp, BlobLen);
  if (BlobLen > 0) and (BlobPtr <> nil) then
    Move(BlobPtr^, Tmp[0], BlobLen);
  if (ADim > 0) and (BlobLen >= ADim * SizeOf(Single)) then
    Move(Tmp[0], AVector[0], ADim * SizeOf(Single));
end;

procedure TSqliteKnowledgeIndex.Search(const AQuery: string;
  AProvider: IEmbeddingProvider; ATopK: Integer; ADedupeBySource: Boolean;
  out AHits: TKnowledgeHits; out AError: string);
var
  K: Integer;
  Match, Err, ModelId: string;
  QueryVec: TEmbeddingVector;
  Stmt: PSqlite3Stmt;
  StepRes: Integer;
  Scored: array of TScoredHit;
  NScored: Integer;
  ChunkVec: TEmbeddingVector;
  BlobLen, Dim, I, HitCount, SrcIdx, SrcCount: Integer;
  BlobPtr: Pointer;
  Row: TScoredHit;
  SourceCounts: TStringList;
begin
  SetLength(AHits, 0);
  AError := '';
  if AProvider = nil then begin
    AError := 'Embedding provider is missing';
    Exit;
  end;
  if ATopK < 1 then
    K := 8
  else
    K := ATopK;
  if K > 50 then
    K := 50;

  Match := SanitizeFtsMatch(AQuery);
  if Match = '' then
    Exit;

  if not AProvider.Embed(AQuery, QueryVec, Err) then begin
    if Trim(Err) <> '' then
      AError := Err
    else
      AError := 'Embedding failed';
    Exit;
  end;

  ModelId := AProvider.ModelId;
  NScored := 0;
  SetLength(Scored, 0);

  if sqlite3_prepare_v2(FDb,
    'SELECT c.id, c.text, c.content_hash, d.id, d.title, d.loc, d.source_id, ' +
    'e.model_id, e.dim, e.embedding_blob ' +
    'FROM chunks_fts ' +
    'JOIN chunks c ON c.rowid = chunks_fts.rowid ' +
    'JOIN documents d ON d.id = c.document_id ' +
    'LEFT JOIN chunk_embeddings e ON e.chunk_id = c.id ' +
    'WHERE chunks_fts MATCH ?1 LIMIT 200',
    -1, @Stmt, nil) <> SQLITE_OK then begin
    AError := 'Knowledge search failed';
    Exit;
  end;

  try
    if sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(Match)), -1, SQLITE_TRANSIENT) <> SQLITE_OK then begin
      AError := 'Knowledge search failed';
      Exit;
    end;
    while True do begin
      StepRes := sqlite3_step(Stmt);
      if StepRes = SQLITE_DONE then Break;
      if StepRes <> SQLITE_ROW then begin
        AError := 'Knowledge search failed';
        Exit;
      end;
      BlobPtr := sqlite3_column_blob(Stmt, 9);
      BlobLen := sqlite3_column_bytes(Stmt, 9);
      Dim := sqlite3_column_int(Stmt, 8);
      if (BlobPtr = nil) or (BlobLen <= 0) then Continue;
      if ColumnText(Stmt, 7) <> ModelId then Continue;
      if Dim <> AProvider.Dimension then Continue;
      if BlobLen <> Dim * SizeOf(Single) then Continue;

      Row.Hit.ChunkId := ColumnText(Stmt, 0);
      Row.Hit.Excerpt := MakeExcerpt(ColumnText(Stmt, 1));
      Row.Hit.ContentHash := ColumnText(Stmt, 2);
      Row.Hit.DocumentId := ColumnText(Stmt, 3);
      Row.Hit.Title := ColumnText(Stmt, 4);
      Row.Hit.Loc := ColumnText(Stmt, 5);
      Row.Hit.SourceId := ColumnText(Stmt, 6);
      BlobBytesToVector(BlobPtr, BlobLen, Dim, ChunkVec);
      Row.Score := Cosine(QueryVec, ChunkVec);
      Row.Hit.Score := Row.Score;
      SetLength(Scored, NScored + 1);
      Scored[NScored] := Row;
      Inc(NScored);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;

  if AError <> '' then
    Exit;
  if NScored = 0 then
    Exit;

  SortScoredDescending(Scored);

  SourceCounts := TStringList.Create;
  try
    SourceCounts.Sorted := True;
    SourceCounts.Duplicates := dupIgnore;
    HitCount := 0;
    SetLength(AHits, 0);
    for I := 0 to NScored - 1 do begin
      if ADedupeBySource then begin
        SrcIdx := SourceCounts.IndexOf(Scored[I].Hit.SourceId);
        if SrcIdx >= 0 then
          SrcCount := PtrInt(SourceCounts.Objects[SrcIdx])
        else
          SrcCount := 0;
        if SrcCount >= 2 then
          Continue;
      end else
        SrcCount := 0;
      SetLength(AHits, HitCount + 1);
      AHits[HitCount] := Scored[I].Hit;
      Inc(HitCount);
      if ADedupeBySource then begin
        SrcIdx := SourceCounts.IndexOf(Scored[I].Hit.SourceId);
        if SrcIdx < 0 then
          SourceCounts.AddObject(Scored[I].Hit.SourceId, TObject(PtrInt(1)))
        else
          SourceCounts.Objects[SrcIdx] := TObject(PtrInt(SrcCount + 1));
      end;
      if HitCount >= K then Break;
    end;
  finally
    SourceCounts.Free;
  end;
end;

end.