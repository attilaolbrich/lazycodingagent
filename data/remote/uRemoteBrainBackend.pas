unit uRemoteBrainBackend;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, fpjson, uRepositoryInterfaces, uRemoteHttp;

function RemoteBrainList(AHttp: IRemoteHttp; const AUrl, ABearer,
  AWorkspaceId, AScope, AStatus: string; out ARows: TBrainMemories): Boolean;
function RemoteBrainAdd(AHttp: IRemoteHttp; const AUrl, ABearer,
  AWorkspaceId: string; const AMemory: TBrainMemory; out AError: string): Boolean;

implementation

uses
  jsonparser, Classes;

const
  S_REMOTE_BRAIN_DOWN = 'remote brain unavailable';
  MAX_REMOTE_MEM = 8;

function JsonStringField(AObj: TJSONObject; const AName: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if AObj = nil then
    Exit;
  D := AObj.Find(AName);
  if (D <> nil) and (D.JSONType = jtString) then
    Result := D.AsString;
end;

function JsonNumberField(AObj: TJSONObject; const AName: string; ADefault: Double): Double;
var
  D: TJSONData;
begin
  Result := ADefault;
  if AObj = nil then
    Exit;
  D := AObj.Find(AName);
  if D = nil then
    Exit;
  if D.JSONType = jtNumber then
    Result := D.AsFloat
  else if D.JSONType = jtString then
    Result := StrToFloatDef(D.AsString, ADefault);
end;

function MemFromJson(AObj: TJSONObject): TBrainMemory;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Id := JsonStringField(AObj, 'id');
  Result.Scope := JsonStringField(AObj, 'scope');
  Result.MemType := JsonStringField(AObj, 'memType');
  Result.Body := JsonStringField(AObj, 'body');
  Result.Status := JsonStringField(AObj, 'status');
  Result.UpdatedAt := JsonStringField(AObj, 'updatedAt');
  Result.EvidenceTraceId := JsonStringField(AObj, 'evidenceTraceId');
  Result.SupersedesId := JsonStringField(AObj, 'supersedesId');
  Result.Confidence := JsonNumberField(AObj, 'confidence', 0);
end;

function ParseBrainList(const AJson: string; out ARows: TBrainMemories): Boolean;
var
  Parser: TJSONParser;
  Root, Item: TJSONObject;
  Arr: TJSONArray;
  Data: TJSONData;
  I, N: Integer;
begin
  Result := False;
  SetLength(ARows, 0);
  if Trim(AJson) = '' then
    Exit;
  try
    Parser := TJSONParser.Create(AJson);
    try
      Data := Parser.Parse;
      if not (Data is TJSONObject) then
        Exit;
      Root := TJSONObject(Data);
      try
      if not (Root.Find('memories') is TJSONArray) then
        Exit(False);
      Arr := TJSONArray(Root.Find('memories'));
      N := 0;
      for I := 0 to Arr.Count - 1 do begin
        if N >= MAX_REMOTE_MEM then
          Break;
        if not (Arr.Items[I] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[I]);
        SetLength(ARows, N + 1);
        ARows[N] := MemFromJson(Item);
        if Trim(ARows[N].Id) = '' then
          SetLength(ARows, N)
        else
          Inc(N);
      end;
      Result := True;
      finally
        Root.Free;
      end;
    finally
      Parser.Free;
    end;
  except
    Result := False;
  end;
end;

function MemoryToJson(const AMemory: TBrainMemory): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('id', AMemory.Id);
  Result.Add('scope', AMemory.Scope);
  Result.Add('memType', AMemory.MemType);
  Result.Add('body', AMemory.Body);
  Result.Add('status', AMemory.Status);
  Result.Add('updatedAt', AMemory.UpdatedAt);
  Result.Add('evidenceTraceId', AMemory.EvidenceTraceId);
  Result.Add('supersedesId', AMemory.SupersedesId);
  Result.Add('confidence', AMemory.Confidence);
end;

function RemoteBrainList(AHttp: IRemoteHttp; const AUrl, ABearer,
  AWorkspaceId, AScope, AStatus: string; out ARows: TBrainMemories): Boolean;
var
  Req: TJSONObject;
  Body, Resp, HttpErr: string;
  HttpCode: Integer;
begin
  Result := False;
  SetLength(ARows, 0);
  if AHttp = nil then
    Exit;
  Req := TJSONObject.Create;
  try
    Req.Add('op', 'list');
    Req.Add('workspaceId', AWorkspaceId);
    Req.Add('scope', AScope);
    Req.Add('status', AStatus);
    Body := Req.AsJSON;
  finally
    Req.Free;
  end;
  if not AHttp.PostJson(AUrl, ABearer, Body, 5000, Resp, HttpErr, HttpCode) then
    Exit;
  Result := ParseBrainList(Resp, ARows);
end;

function RemoteBrainAdd(AHttp: IRemoteHttp; const AUrl, ABearer,
  AWorkspaceId: string; const AMemory: TBrainMemory; out AError: string): Boolean;
var
  Req, MemObj: TJSONObject;
  Body, Resp, HttpErr: string;
  HttpCode: Integer;
begin
  Result := False;
  AError := S_REMOTE_BRAIN_DOWN;
  if AHttp = nil then
    Exit;
  Req := TJSONObject.Create;
  try
    Req.Add('op', 'add');
    Req.Add('workspaceId', AWorkspaceId);
    MemObj := MemoryToJson(AMemory);
    Req.Add('memory', MemObj);
    Body := Req.AsJSON;
  finally
    Req.Free;
  end;
  if not AHttp.PostJson(AUrl, ABearer, Body, 5000, Resp, HttpErr, HttpCode) then
    Exit;
  AError := '';
  Result := True;
end;

end.