unit uAgentRoles;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uRepositoryInterfaces;

function IsWriteTool(const AToolName: string): Boolean;
function RoleAllowsTool(const ARole: TAgentRoleRow; const AToolName: string): Boolean;
function TryAuthorizeTool(const AWorkspaceId, ARoleId, AToolName: string;
  out ADenyReason: string): Boolean;

implementation

uses
  fpjson, jsonparser, uAppDatabase;

const
  S_DENY = 'Tool not permitted for this role';

function IsWriteTool(const AToolName: string): Boolean;
begin
  Result := SameText(AToolName, 'write_file')
    or SameText(AToolName, 'edit_file')
    or SameText(AToolName, 'apply_patch')
    or SameText(AToolName, 'shell')
    or SameText(AToolName, 'create_plan_file');
end;

function ParseToolsList(const AToolsJson: string; out AList: TStringList): Boolean;
var
  Data: TJSONData;
  Arr: TJSONArray;
  I: Integer;
begin
  Result := False;
  AList := nil;
  if Trim(AToolsJson) = '' then
    Exit;
  try
    Data := GetJSON(AToolsJson);
  except
    Exit;
  end;
  if not (Data is TJSONArray) then begin
    Data.Free;
    Exit;
  end;
  AList := TStringList.Create;
  Arr := TJSONArray(Data);
  try
    for I := 0 to Arr.Count - 1 do begin
      if Arr.Items[I].JSONType <> jtString then begin
        AList.Free;
        AList := nil;
        Exit;
      end;
      AList.Add(Arr.Items[I].AsString);
    end;
    Result := True;
  finally
    Data.Free;
  end;
end;

function RoleAllowsTool(const ARole: TAgentRoleRow; const AToolName: string): Boolean;
var
  SL: TStringList;
  I: Integer;
  Listed: Boolean;
begin
  Result := False;
  if Trim(AToolName) = '' then
    Exit;
  if IsWriteTool(AToolName) and (not ARole.AllowWrite) then
    Exit;
  if not ParseToolsList(ARole.ToolsJson, SL) then
    Exit;
  try
    Listed := False;
    for I := 0 to SL.Count - 1 do
      if SameText(SL[I], AToolName) then begin
        Listed := True;
        Break;
      end;
    Result := Listed;
  finally
    SL.Free;
  end;
end;

function TryAuthorizeTool(const AWorkspaceId, ARoleId, AToolName: string;
  out ADenyReason: string): Boolean;
begin
  ADenyReason := '';
  if Trim(ARoleId) = '' then
    Exit(True);
  if Trim(AWorkspaceId) = '' then begin
    ADenyReason := S_DENY;
    Exit(False);
  end;
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  if not TAppDatabase.AgentRoles(AWorkspaceId).ToolAllowed(ARoleId, AToolName) then begin
    ADenyReason := S_DENY;
    Exit(False);
  end;
  Result := True;
end;

end.