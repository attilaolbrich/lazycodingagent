{ Supported subset: uncompressed PDF 1.x; literal strings followed by Tj only.
  No stream inflation (/FlateDecode => Unsupported PDF). No xref or full parser. }
unit uPdfText;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

function TryExtractPdfText(const AFileName: string; out AText, AError: string): Boolean;

implementation

uses
  Classes;

const
  MAX_PDF_BYTES = 10 * 1024 * 1024;

function IsSpace8(C: AnsiChar): Boolean; inline;
begin
  Result := C in [#9, #10, #13, #32];
end;

function DecodePdfLiteral(const Src: AnsiString; StartPos, EndPos: Integer;
  out Decoded: AnsiString): Boolean;
var
  I: Integer;
  C: AnsiChar;
begin
  Result := False;
  Decoded := '';
  I := StartPos;
  while I <= EndPos do
  begin
    C := Src[I];
    if C = '\' then
    begin
      if I >= EndPos then
        Exit;
      Inc(I);
      C := Src[I];
      if C = '\' then
        Decoded := Decoded + '\'
      else if C = '(' then
        Decoded := Decoded + '('
      else if C = ')' then
        Decoded := Decoded + ')'
      else
        Exit;
    end
    else
      Decoded := Decoded + C;
    Inc(I);
  end;
  Result := True;
end;

function AfterClosingParenIsTj(const Raw: AnsiString; ClosePos: Integer): Boolean;
var
  P: Integer;
begin
  P := ClosePos + 1;
  while (P <= Length(Raw)) and IsSpace8(Raw[P]) do
    Inc(P);
  if P + 1 > Length(Raw) then
    Exit(False);
  Result := (Raw[P] = 'T') and (Raw[P + 1] = 'j');
end;

function ExtractTjLiterals(const Raw: AnsiString; out Parts: TStringList): Boolean;
var
  I, StartLit, ClosePos: Integer;
  Lit: AnsiString;
begin
  Result := False;
  Parts.Clear;
  I := 1;
  while I <= Length(Raw) do
  begin
    if Raw[I] = '(' then
    begin
      StartLit := I + 1;
      Inc(I);
      ClosePos := 0;
      while I <= Length(Raw) do
      begin
        if Raw[I] = '\' then
        begin
          Inc(I);
          if I > Length(Raw) then
            Exit;
        end
        else if Raw[I] = ')' then
        begin
          ClosePos := I;
          Break;
        end;
        Inc(I);
      end;
      if ClosePos = 0 then
        Exit;
      if AfterClosingParenIsTj(Raw, ClosePos) then
      begin
        if not DecodePdfLiteral(Raw, StartLit, ClosePos - 1, Lit) then
          Exit;
        Parts.Add(string(Lit));
      end;
      I := ClosePos;
    end;
    Inc(I);
  end;
  Result := True;
end;

function TryExtractPdfText(const AFileName: string; out AText, AError: string): Boolean;
var
  FS: TFileStream;
  Raw: AnsiString;
  Parts: TStringList;
  Sz: Int64;
  N: Integer;
begin
  Result := False;
  AText := '';
  AError := '';
  if not FileExists(AFileName) then
  begin
    AError := 'Unsupported PDF';
    Exit;
  end;
  FS := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
  try
    Sz := FS.Size;
    if Sz > MAX_PDF_BYTES then
    begin
      AError := 'File exceeds 10 MiB';
      Exit;
    end;
    if Sz = 0 then
    begin
      AError := 'Unsupported PDF';
      Exit;
    end;
    SetLength(Raw, Sz);
    FS.ReadBuffer(Raw[1], LongInt(Sz));
  finally
    FS.Free;
  end;
  if (Length(Raw) >= 3) and (Raw[1] = #239) and (Raw[2] = #187) and (Raw[3] = #191) then
    Delete(Raw, 1, 3);
  if (Length(Raw) < 5) or (Raw[1] <> '%') or (Raw[2] <> 'P') or (Raw[3] <> 'D') or
     (Raw[4] <> 'F') then
  begin
    AError := 'Unsupported PDF';
    Exit;
  end;
  if Pos(AnsiString('/FlateDecode'), Raw) > 0 then
  begin
    AError := 'Unsupported PDF';
    Exit;
  end;
  Parts := TStringList.Create;
  try
    if not ExtractTjLiterals(Raw, Parts) then
    begin
      AError := 'Unsupported PDF';
      Exit;
    end;
    if Parts.Count = 0 then
    begin
      AError := 'No text layer in PDF';
      Exit;
    end;
    AText := '';
    for N := 0 to Parts.Count - 1 do
    begin
      if N > 0 then
        AText := AText + ' ';
      AText := AText + Parts[N];
    end;
    AText := Trim(AText);
    if Length(AText) < 20 then
    begin
      AText := '';
      AError := 'No text layer in PDF';
      Exit;
    end;
    Result := True;
  finally
    Parts.Free;
  end;
end;

end.