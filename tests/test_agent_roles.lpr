program test_agent_roles;

{$mode objfpc}{$H+}

uses
  SysUtils, uAppDatabase, uRepositoryInterfaces, uAgentRoles;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-rolestest-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

const
  WsId = 'test-ws-roles';

procedure TestSchemaAndSeeds;
var
  Roles: IAgentRoleRepository;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    if TAppDatabase.SchemaVersion(adsWorkspace, WsId) <> 8 then
      Fail('Expected workspace schema version 8');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'agent_roles') then
      Fail('Workspace missing agent_roles table');
    Roles := TAppDatabase.AgentRoles(WsId);
    if Roles.ToolAllowed('role-reviewer', 'write_file') then
      Fail('Reviewer must not allow write_file');
    if not Roles.ToolAllowed('role-reviewer', 'read_file') then
      Fail('Reviewer must allow read_file');
    if not Roles.ToolAllowed('role-reviewer', 'search_knowledge') then
      Fail('Reviewer must allow search_knowledge');
    if not Roles.ToolAllowed('role-coder', 'write_file') then
      Fail('Coder must allow write_file');
    if Roles.ToolAllowed('role-planner', 'write_file') then
      Fail('Planner must not allow write_file');
    if not Roles.ToolAllowed('role-planner', 'read_file') then
      Fail('Planner must allow read_file');
    if Roles.ToolAllowed('role-coder', 'not_a_tool') then
      Fail('Unknown tool must be denied');
    if Roles.ToolAllowed('nope', 'read_file') then
      Fail('Missing role must be denied');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestCustomRoles;
var
  Roles: IAgentRoleRepository;
  Row: TAgentRoleRow;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Roles := TAppDatabase.AgentRoles(WsId);
    Row.Id := 'role-empty';
    Row.Name := 'Empty';
    Row.Instructions := '';
    Row.ModelId := '';
    Row.ToolsJson := '[]';
    Row.AllowWrite := True;
    Row.MaxSteps := 20;
    Row.MaxRetries := 3;
    Roles.Upsert(Row);
    if Roles.ToolAllowed('role-empty', 'write_file') then
      Fail('Empty allow-list must deny write_file');
    if Roles.ToolAllowed('role-empty', 'read_file') then
      Fail('Empty allow-list must deny read_file');

    Row.Id := 'role-listed-but-readonly';
    Row.ToolsJson := '["write_file","read_file"]';
    Row.AllowWrite := False;
    Roles.Upsert(Row);
    if Roles.ToolAllowed('role-listed-but-readonly', 'write_file') then
      Fail('allow_write 0 must block listed write_file');

    Row.Id := 'role-bad-json';
    Row.ToolsJson := 'not-json';
    Row.AllowWrite := True;
    Roles.Upsert(Row);
    if Roles.ToolAllowed('role-bad-json', 'read_file') then
      Fail('Invalid tools_json must deny');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestTryAuthorizeEmptyRole;
var
  Reason: string;
  Counter: Integer;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  if not TryAuthorizeTool(WsId, '', 'write_file', Reason) then
    Fail('Empty role id must authorize without DB');
  if Reason <> '' then
    Fail('Empty role deny reason must be empty');

  Counter := 0;
  if TryAuthorizeTool(WsId, 'role-reviewer', 'write_file', Reason) then
    Inc(Counter);
  if Counter <> 0 then
    Fail('Reviewer write_file must not authorize');
  if Reason <> 'Tool not permitted for this role' then
    Fail('Unexpected deny reason: ' + Reason);
end;

begin
  TestTryAuthorizeEmptyRole;
  TestSchemaAndSeeds;
  TestCustomRoles;
  WriteLn('Agent role tests passed.');
end.