program test_vector_math;

{$mode objfpc}{$H+}

uses
  SysUtils, uVectorMath, uEmbeddingProvider;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

procedure TestCosine;
var
  V, A, B, Z: TEmbeddingVector;
  C: Single;
begin
  SetLength(V, 2);
  V[0] := 3;
  V[1] := 4;
  C := Cosine(V, V);
  if Abs(C - 1.0) > 0.0001 then
    Fail(Format('Self cosine expected ~1, got %f', [C]));

  SetLength(A, 2);
  A[0] := 1;
  A[1] := 0;
  SetLength(B, 2);
  B[0] := 0;
  B[1] := 1;
  if Abs(Cosine(A, B)) > 0.0001 then
    Fail('Orthogonal cosine expected 0');

  SetLength(A, 2);
  SetLength(B, 3);
  if Cosine(A, B) <> 0 then
    Fail('Length mismatch cosine expected 0');

  SetLength(Z, 2);
  Z[0] := 0;
  Z[1] := 0;
  SetLength(A, 2);
  A[0] := 1;
  A[1] := 0;
  if Cosine(Z, A) <> 0 then
    Fail('Zero vector cosine expected 0');
end;

begin
  TestCosine;
  WriteLn('Vector math tests passed.');
end.