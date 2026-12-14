program test_app_database;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-dbtest-' + IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

procedure TestGlobalRoundTrip(const Probe: string);
var
  ReadBack: string;
  DbPath: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenGlobal;
  try
    if TAppDatabase.SchemaVersion(adsGlobal) <> 3 then
      Fail('Expected schema version 3 on global database');
    if TAppDatabase.TableExists(adsGlobal, '', 'sessions') then
      Fail('Global database must not have sessions table');
    if TAppDatabase.TableExists(adsGlobal, '', 'messages') then
      Fail('Global database must not have messages table');
    TAppDatabase.GlobalSettings.SetString('m0.probe', Probe);
  finally
    TAppDatabase.CloseGlobal;
  end;
  DbPath := TAppDatabase.ConfigRoot + 'global.db';
  if not FileExists(DbPath) then
    Fail('global.db was not created at ' + DbPath);
  TAppDatabase.OpenGlobal;
  try
    if not TAppDatabase.GlobalSettings.TryGet('m0.probe', ReadBack) then
      Fail('m0.probe missing after reopen');
    if ReadBack <> Probe then
      Fail('m0.probe value mismatch after reopen');
    if TAppDatabase.SchemaVersion(adsGlobal) <> 3 then
      Fail('Schema version mismatch after reopen');
  finally
    TAppDatabase.CloseGlobal;
  end;
end;

procedure TestWorkspaceSchema;
const
  WsId = 'test-ws-1';
var
  DbPath: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    if TAppDatabase.SchemaVersion(adsWorkspace, WsId) <> 1 then
      Fail('Expected schema version 1 on workspace database');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'sessions') then
      Fail('Workspace missing sessions table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'messages') then
      Fail('Workspace missing messages table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'session_prefs') then
      Fail('Workspace missing session_prefs table');
    if TAppDatabase.TableExists(adsWorkspace, WsId, 'workspaces') then
      Fail('Workspace must not have workspaces table');
    if TAppDatabase.TableExists(adsWorkspace, WsId, 'llm_providers') then
      Fail('Workspace must not have llm_providers table');
    if TAppDatabase.TableExists(adsWorkspace, WsId, 'mcp_connections') then
      Fail('Workspace must not have mcp_connections table');
    if TAppDatabase.TableExists(adsWorkspace, WsId, 'saved_models') then
      Fail('Workspace must not have saved_models table');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
  DbPath := TAppDatabase.ConfigRoot + 'workspaces' + PathDelim + WsId + PathDelim + 'workspace.db';
  if not FileExists(DbPath) then
    Fail('workspace.db was not created at ' + DbPath);
  TAppDatabase.OpenWorkspace(WsId);
  try
    if TAppDatabase.SchemaVersion(adsWorkspace, WsId) <> 1 then
      Fail('Workspace schema version mismatch after reopen');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestRejectBadWorkspaceIds;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  try
    TAppDatabase.OpenWorkspace('../evil');
    Fail('OpenWorkspace(../evil): expected exception');
  except
    on E: Exception do
      if Pos('Invalid workspace id', E.Message) = 0 then
        Fail('OpenWorkspace(../evil): wrong exception: ' + E.Message);
  end;
  try
    TAppDatabase.OpenWorkspace('');
    Fail('OpenWorkspace(empty): expected exception');
  except
    on E: Exception do
      if Pos('Workspace id is required', E.Message) = 0 then
        Fail('OpenWorkspace(empty): wrong exception: ' + E.Message);
  end;
end;

var
  Probe: string;
begin
  Probe := 'probe-' + IntToStr(Random(MaxInt));
  TestGlobalRoundTrip(Probe);
  TestWorkspaceSchema;
  TestRejectBadWorkspaceIds;
  TAppDatabase.ClearConfigRootOverride;
  WriteLn('SQLite app database tests passed.');
end.