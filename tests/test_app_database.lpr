program test_app_database;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces;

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
    if TAppDatabase.SchemaVersion(adsGlobal) <> 4 then
      Fail('Expected schema version 4 on global database');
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
    if TAppDatabase.SchemaVersion(adsGlobal) <> 4 then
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
    if TAppDatabase.TableExists(adsWorkspace, WsId, 'syntax_schemes') then
      Fail('Workspace must not have syntax_schemes table');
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

procedure TestSyntaxSchemes;
const
  CustomId = 'test-scheme-custom';
  CustomJson = '{"name":"Custom test","tokenColors":[{"scope":"comment","settings":{"foreground":"#111111"}}]}';
var
  Repo: ISyntaxSchemeRepository;
  Rows: TSyntaxSchemeRows;
  Custom: TSyntaxSchemeRow;
  Err: string;
  I: Integer;
  FoundBuiltin: Boolean;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenGlobal;
  try
    if not TAppDatabase.TableExists(adsGlobal, '', 'syntax_schemes') then
      Fail('Global missing syntax_schemes table');
    Repo := TAppDatabase.GlobalSyntaxSchemes;
    Repo.LoadAll(Rows);
    FoundBuiltin := False;
    for I := 0 to High(Rows) do
      if Rows[I].Id = 'builtin-generic' then begin
        FoundBuiltin := True;
        if not Rows[I].BuiltIn then
          Fail('builtin-generic must be built_in');
        if Rows[I].Name <> 'Generic C-like' then
          Fail('builtin-generic name mismatch');
      end;
    if not FoundBuiltin then
      Fail('builtin-generic seed missing');

    Custom.Id := CustomId;
    Custom.Name := 'Custom test';
    Custom.JsonBody := CustomJson;
    Custom.UpdatedAt := '2026-06-01T12:00:00';
    Custom.BuiltIn := False;
    Repo.Upsert(Custom);
  finally
    TAppDatabase.CloseGlobal;
  end;

  TAppDatabase.OpenGlobal;
  try
    Repo := TAppDatabase.GlobalSyntaxSchemes;
    Repo.LoadAll(Rows);
    FoundBuiltin := False;
  finally
    TAppDatabase.CloseGlobal;
  end;
  for I := 0 to High(Rows) do
    if Rows[I].Id = CustomId then begin
      if Rows[I].JsonBody <> CustomJson then
        Fail('Custom scheme json_body mismatch after reopen');
      Exit;
    end;
  Fail('Custom scheme missing after reopen');

  TAppDatabase.OpenGlobal;
  try
    Repo := TAppDatabase.GlobalSyntaxSchemes;
    if Repo.DeleteCustom('builtin-generic', Err) then
      Fail('DeleteCustom builtin-generic should return false');
    if Err = '' then
      Fail('DeleteCustom builtin-generic should set AError');
    Repo.LoadAll(Rows);
    FoundBuiltin := False;
    for I := 0 to High(Rows) do
      if Rows[I].Id = 'builtin-generic' then
        FoundBuiltin := True;
    if not FoundBuiltin then
      Fail('builtin-generic row removed incorrectly');

    if not Repo.DeleteCustom(CustomId, Err) then
      Fail('DeleteCustom custom scheme should succeed: ' + Err);
    Repo.LoadAll(Rows);
    for I := 0 to High(Rows) do
      if Rows[I].Id = CustomId then
        Fail('Custom scheme should be deleted');
  finally
    TAppDatabase.CloseGlobal;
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
  TestSyntaxSchemes;
  TestWorkspaceSchema;
  TestRejectBadWorkspaceIds;
  TAppDatabase.ClearConfigRootOverride;
  WriteLn('SQLite app database tests passed.');
end.