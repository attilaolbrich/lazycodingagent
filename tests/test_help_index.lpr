program test_help_index;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, fpjson, jsonparser;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function JsonArrayHas(const AArr: TJSONArray; const AValue: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to AArr.Count - 1 do
    if AArr.Items[I] is TJSONString then
      if TJSONString(AArr.Items[I]).AsString = AValue then
        Exit(True);
end;

var
  Path: string;
  SL: TStringList;
  Data: TJSONData;
  Root: TJSONArray;
  Entry: TJSONObject;
  Kw: TJSONArray;
  I: Integer;
begin
  if ParamCount < 1 then
    Fail('Pass the path to help/index.json');
  Path := ParamStr(1);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Data := GetJSON(SL.Text);
  finally
    SL.Free;
  end;
  if not (Data is TJSONArray) then begin
    Data.Free;
    Fail('index.json root must be a JSON array');
  end;
  Root := TJSONArray(Data);
  Entry := nil;
  for I := 0 to Root.Count - 1 do begin
    if not (Root.Items[I] is TJSONObject) then Continue;
    if TJSONObject(Root.Items[I]).Get('id', '') = 'app-data-storage' then begin
      Entry := TJSONObject(Root.Items[I]);
      Break;
    end;
  end;
  if Entry = nil then begin
    Data.Free;
    Fail('app-data-storage topic missing');
  end;
  if not (Entry.Find('keywords') is TJSONArray) then begin
    Data.Free;
    Fail('app-data-storage keywords must be an array');
  end;
  Kw := TJSONArray(Entry.Find('keywords'));
  if not JsonArrayHas(Kw, 'workspace.db') then
    Fail('keywords must include workspace.db');
  if not JsonArrayHas(Kw, 'backup') then
    Fail('keywords must include backup');
  if not JsonArrayHas(Kw, 'sqlite') then
    Fail('keywords must include sqlite');
  if JsonArrayHas(Kw, 'legacy') then
    Fail('keywords must not include legacy');
  if JsonArrayHas(Kw, 'ini') then
    Fail('keywords must not include ini');
  Data.Free;
  WriteLn('Help index test passed.');
end.