unit uChatMessageJson;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, fpjson, uAgentTypes;

function DateTimeToJsonIso(ADt: TDateTime): string;
function SafeJsonIsoToDateTime(const S: string): TDateTime;
function MessageToJson(const AMsg: TChatMessage): TJSONObject;
procedure MessageFromJson(AObj: TJSONObject; out AMsg: TChatMessage);
procedure ChatMessageToolAndAttachmentJson(const AMsg: TChatMessage; out AToolCallsJson, AAttachmentsJson: string);
procedure MessageFromDbColumns(const ARole, AContent, AToolCallId, AVisualSummary, ATimestamp, AToolCallsJson, AAttachmentsJson: string; ATokensUsed: Integer; out AMsg: TChatMessage);

implementation

uses
  jsonparser, DateUtils;

function JsonIsoToDateTime(const S: string): TDateTime;
var
  T: string;
  Y, Mo, D, H, Mi, Se: Integer;
  DotPos, ZPos: Integer;
begin
  T := Trim(S);
  if T = '' then
    Exit(Now);

  ZPos := Pos('Z', T);
  if ZPos > 0 then
    T := Copy(T, 1, ZPos - 1);
  DotPos := Pos('.', T);
  if DotPos > 0 then
    T := Copy(T, 1, DotPos - 1);

  if Length(T) < 19 then
    Exit(Now);
  if (T[5] <> '-') or (T[8] <> '-') or (T[11] <> 'T') or (T[14] <> ':') or (T[17] <> ':') then
    Exit(Now);

  Y := StrToIntDef(Copy(T, 1, 4), 0);
  Mo := StrToIntDef(Copy(T, 6, 2), 0);
  D := StrToIntDef(Copy(T, 9, 2), 0);
  H := StrToIntDef(Copy(T, 12, 2), 0);
  Mi := StrToIntDef(Copy(T, 15, 2), 0);
  Se := StrToIntDef(Copy(T, 18, 2), 0);

  if not TryEncodeDateTime(Y, Mo, D, H, Mi, Se, 0, Result) then
    Result := Now;
end;

function DateTimeToJsonIso(ADt: TDateTime): string;
begin
  Result := FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss', ADt);
end;

function SafeJsonIsoToDateTime(const S: string): TDateTime;
begin
  try
    Result := JsonIsoToDateTime(S);
  except
    Result := Now;
  end;
end;

function MessageToJson(const AMsg: TChatMessage): TJSONObject;
var
  O, TC, AttObj: TJSONObject;
  TCs, Atts: TJSONArray;
  I: Integer;
begin
  O := TJSONObject.Create;
  O.Add('role', ChatRoleToString(AMsg.Role));
  O.Add('content', AMsg.Content);
  O.Add('toolCallId', AMsg.ToolCallId);
  O.Add('timestamp', DateTimeToJsonIso(AMsg.Timestamp));
  O.Add('tokensUsed', AMsg.TokensUsed);
  O.Add('visualSummary', AMsg.VisualSummary);
  TCs := TJSONArray.Create;
  for I := 0 to High(AMsg.ToolCalls) do begin
    TC := TJSONObject.Create;
    TC.Add('id', AMsg.ToolCalls[I].Id);
    TC.Add('name', AMsg.ToolCalls[I].Name);
    TC.Add('argumentsJson', AMsg.ToolCalls[I].ArgumentsJson);
    TCs.Add(TC);
  end;
  O.Add('toolCalls', TCs);
  Atts := TJSONArray.Create;
  for I := 0 to High(AMsg.Attachments) do begin
    AttObj := TJSONObject.Create;
    AttObj.Add('kind', ChatAttachmentKindToString(AMsg.Attachments[I].Kind));
    AttObj.Add('path', AMsg.Attachments[I].RelativePath);
    AttObj.Add('mime', AMsg.Attachments[I].MimeType);
    AttObj.Add('name', AMsg.Attachments[I].OriginalName);
    AttObj.Add('width', AMsg.Attachments[I].Width);
    AttObj.Add('height', AMsg.Attachments[I].Height);
    Atts.Add(AttObj);
  end;
  O.Add('attachments', Atts);
  Result := O;
end;

procedure MessageFromJson(AObj: TJSONObject; out AMsg: TChatMessage);
var
  Arr: TJSONArray;
  I: Integer;
  TCObj, AttObj: TJSONObject;
begin
  AMsg := StringToChatRole(AObj.Get('role', 'user'));
  AMsg.Content := AObj.Get('content', '');
  AMsg.ToolCallId := AObj.Get('toolCallId', '');
  AMsg.TokensUsed := AObj.Get('tokensUsed', 0);
  AMsg.VisualSummary := AObj.Get('visualSummary', '');
  if AObj.Find('timestamp') <> nil then
    AMsg.Timestamp := SafeJsonIsoToDateTime(AObj.Get('timestamp', ''))
  else
    AMsg.Timestamp := Now;
  SetLength(AMsg.ToolCalls, 0);
  if AObj.Find('toolCalls') is TJSONArray then begin
    Arr := TJSONArray(AObj.Find('toolCalls'));
    SetLength(AMsg.ToolCalls, Arr.Count);
    for I := 0 to Arr.Count - 1 do begin
      if not (Arr.Items[I] is TJSONObject) then Continue;
      TCObj := TJSONObject(Arr.Items[I]);
      AMsg.ToolCalls[I].Id := TCObj.Get('id', '');
      AMsg.ToolCalls[I].Name := TCObj.Get('name', '');
      AMsg.ToolCalls[I].ArgumentsJson := TCObj.Get('argumentsJson', '');
    end;
  end;
  SetLength(AMsg.Attachments, 0);
  if AObj.Find('attachments') is TJSONArray then begin
    Arr := TJSONArray(AObj.Find('attachments'));
    SetLength(AMsg.Attachments, Arr.Count);
    for I := 0 to Arr.Count - 1 do begin
      if not (Arr.Items[I] is TJSONObject) then Continue;
      AttObj := TJSONObject(Arr.Items[I]);
      AMsg.Attachments[I].Kind := StringToChatAttachmentKind(AttObj.Get('kind', 'image'));
      AMsg.Attachments[I].RelativePath := AttObj.Get('path', '');
      AMsg.Attachments[I].MimeType := AttObj.Get('mime', '');
      AMsg.Attachments[I].OriginalName := AttObj.Get('name', '');
      AMsg.Attachments[I].Width := AttObj.Get('width', 0);
      AMsg.Attachments[I].Height := AttObj.Get('height', 0);
    end;
  end;
end;

procedure ChatMessageToolAndAttachmentJson(const AMsg: TChatMessage; out AToolCallsJson, AAttachmentsJson: string);
var
  Full: TJSONObject;
  Tc, At: TJSONData;
begin
  AToolCallsJson := '[]';
  AAttachmentsJson := '[]';
  Full := MessageToJson(AMsg);
  try
    Tc := Full.Find('toolCalls');
    if Tc <> nil then
      AToolCallsJson := Tc.AsJSON;
    At := Full.Find('attachments');
    if At <> nil then
      AAttachmentsJson := At.AsJSON;
  finally
    Full.Free;
  end;
end;

procedure MessageFromDbColumns(const ARole, AContent, AToolCallId, AVisualSummary, ATimestamp,
  AToolCallsJson, AAttachmentsJson: string; ATokensUsed: Integer; out AMsg: TChatMessage);
var
  O: TJSONObject;
  TcData, AtData: TJSONData;
begin
  O := TJSONObject.Create;
  try
    O.Add('role', ARole);
    O.Add('content', AContent);
    O.Add('toolCallId', AToolCallId);
    O.Add('tokensUsed', ATokensUsed);
    O.Add('visualSummary', AVisualSummary);
    O.Add('timestamp', ATimestamp);
    if Trim(AToolCallsJson) <> '' then begin
      TcData := GetJSON(AToolCallsJson);
      O.Add('toolCalls', TcData);
    end else
      O.Add('toolCalls', TJSONArray.Create);
    if Trim(AAttachmentsJson) <> '' then begin
      AtData := GetJSON(AAttachmentsJson);
      O.Add('attachments', AtData);
    end else
      O.Add('attachments', TJSONArray.Create);
    MessageFromJson(O, AMsg);
  finally
    O.Free;
  end;
end;

end.