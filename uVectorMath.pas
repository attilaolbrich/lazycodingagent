unit uVectorMath;

{$mode ObjFPC}{$H+}

interface

uses
  uEmbeddingProvider;

function Dot(const A, B: TEmbeddingVector): Single;
function L2Norm(const A: TEmbeddingVector): Single;
function Cosine(const A, B: TEmbeddingVector): Single;

implementation

uses
  Math;

function Dot(const A, B: TEmbeddingVector): Single;
var
  I: Integer;
begin
  Result := 0;
  if Length(A) <> Length(B) then
    Exit;
  for I := 0 to High(A) do
    Result := Result + A[I] * B[I];
end;

function L2Norm(const A: TEmbeddingVector): Single;
begin
  Result := Sqrt(Dot(A, A));
end;

function Cosine(const A, B: TEmbeddingVector): Single;
var
  Na, Nb: Single;
begin
  Result := 0;
  if Length(A) <> Length(B) then
    Exit;
  if Length(A) = 0 then
    Exit;
  Na := L2Norm(A);
  Nb := L2Norm(B);
  if (Na = 0) or (Nb = 0) then
    Exit;
  Result := Dot(A, B) / (Na * Nb);
end;

end.