program test_app_database;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uSqliteKnowledgeSchemaProbe;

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
    if TAppDatabase.SchemaVersion(adsGlobal) <> 5 then
      Fail('Expected schema version 5 on global database');
    if TAppDatabase.TableExists(adsGlobal, '', 'sessions') then
      Fail('Global database must not have sessions table');
    if TAppDatabase.TableExists(adsGlobal, '', 'messages') then
      Fail('Global database must not have messages table');
    if TAppDatabase.TableExists(adsGlobal, '', 'execution_traces') then
      Fail('Global database must not have execution_traces table');
    if TAppDatabase.TableExists(adsGlobal, '', 'execution_plans') then
      Fail('Global database must not have execution_plans table');
    if TAppDatabase.TableExists(adsGlobal, '', 'chunks') then
      Fail('Global database must not have chunks table');
    if not TAppDatabase.TableExists(adsGlobal, '', 'brain_memories') then
      Fail('Global missing brain_memories table');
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
    if TAppDatabase.SchemaVersion(adsGlobal) <> 5 then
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
    if TAppDatabase.SchemaVersion(adsWorkspace, WsId) <> 8 then
      Fail('Expected schema version 7 on workspace database');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'sessions') then
      Fail('Workspace missing sessions table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'messages') then
      Fail('Workspace missing messages table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'session_prefs') then
      Fail('Workspace missing session_prefs table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'execution_traces') then
      Fail('Workspace missing execution_traces table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'execution_trace_entries') then
      Fail('Workspace missing execution_trace_entries table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'execution_plans') then
      Fail('Workspace missing execution_plans table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'execution_tasks') then
      Fail('Workspace missing execution_tasks table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'knowledge_sources') then
      Fail('Workspace missing knowledge_sources table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'documents') then
      Fail('Workspace missing documents table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'chunks') then
      Fail('Workspace missing chunks table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'chunk_embeddings') then
      Fail('Workspace missing chunk_embeddings table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'ingest_jobs') then
      Fail('Workspace missing ingest_jobs table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'chunks_fts') then
      Fail('Workspace missing chunks_fts table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'agent_roles') then
      Fail('Workspace missing agent_roles table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'workflow_artifacts') then
      Fail('Workspace missing workflow_artifacts table');
    if not TAppDatabase.TableExists(adsWorkspace, WsId, 'brain_memories') then
      Fail('Workspace missing brain_memories table');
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
    if TAppDatabase.SchemaVersion(adsWorkspace, WsId) <> 8 then
      Fail('Workspace schema version mismatch after reopen');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestExecutionTraces;
const
  WsId = 'test-ws-trace';
var
  Repo: IExecutionTraceRepository;
  TraceId, SessId, CreatedAt: string;
  Rows: TTraceEntryRows;
  Row: TTraceEntryRow;
  I: Integer;
  BadThrown: Boolean;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    TraceId := Repo.StartTrace('sess-1');
    if not Repo.FindTrace(TraceId, SessId, CreatedAt) then
      Fail('FindTrace should find new trace');
    if SessId <> 'sess-1' then
      Fail('Trace session id mismatch');

  Row.Seq := 0;
  Row.CreatedAt := '';
  Row.SummaryText := 'sum-prompt';
  Row.PayloadText := 'prompt-body';
  Row.ToolName := '';
  Row.ToolArgsJson := '';
  Row.ToolOutputJson := '';
  Row.ToolSuccess := False;
  Row.Step := 0;
  Row.MaxSteps := 0;
  Row.Kind := 'user_prompt';
  Repo.AppendEntry(TraceId, Row);

  Row.Kind := 'tool';
  Row.SummaryText := 'sum-tool';
  Row.PayloadText := 'tool-body';
  Row.ToolName := 'Shell';
  Row.ToolArgsJson := '{"command":"echo hi"}';
  Row.ToolOutputJson := '{"out":"hi"}';
  Row.ToolSuccess := True;
  Row.Step := 2;
  Row.MaxSteps := 8;
  Repo.AppendEntry(TraceId, Row);

  Row.Kind := 'assistant';
  Row.SummaryText := 'sum-assistant';
  Row.PayloadText := 'assistant-body';
  Row.ToolName := '';
  Row.ToolArgsJson := '';
  Row.ToolOutputJson := '';
  Row.ToolSuccess := False;
  Row.Step := 0;
  Row.MaxSteps := 0;
  Repo.AppendEntry(TraceId, Row);

  Row.Kind := 'llm_wire';
  Row.SummaryText := 'sum-wire';
  Row.PayloadText := 'wire-body';
  Repo.AppendEntry(TraceId, Row);
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;

  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    Repo.LoadEntries(TraceId, Rows);
    if Length(Rows) <> 4 then
      Fail('Expected 4 trace entries after reopen');
    if Rows[0].Seq <> 1 then Fail('Entry 1 seq');
    if Rows[0].PayloadText <> 'prompt-body' then Fail('Entry 1 payload');
    if Rows[1].Seq <> 2 then Fail('Entry 2 seq');
    if Rows[1].Kind <> 'tool' then Fail('Entry 2 kind');
    if Rows[1].ToolName <> 'Shell' then Fail('Entry 2 tool name');
    if Rows[1].ToolArgsJson <> '{"command":"echo hi"}' then Fail('Entry 2 tool args');
    if Rows[1].ToolOutputJson <> '{"out":"hi"}' then Fail('Entry 2 tool output');
    if not Rows[1].ToolSuccess then Fail('Entry 2 tool success');
    if Rows[1].Step <> 2 then Fail('Entry 2 step');
    if Rows[1].MaxSteps <> 8 then Fail('Entry 2 max_steps');
    if Rows[2].PayloadText <> 'assistant-body' then Fail('Entry 3 payload');
    if Rows[3].PayloadText <> 'wire-body' then Fail('Entry 4 payload');
    for I := 0 to High(Rows) do
      if Rows[I].Seq <> I + 1 then
        Fail('Entries not in seq order');

    Repo.DeleteTrace(TraceId);
    Repo.LoadEntries(TraceId, Rows);
    if Length(Rows) <> 0 then
      Fail('Entries should be gone after DeleteTrace');
    if Repo.FindTrace(TraceId, SessId, CreatedAt) then
      Fail('Trace should be gone after DeleteTrace');

    TraceId := Repo.StartTrace('sess-2');
    Row.Seq := 0;
    Row.Kind := 'assistant';
    Row.PayloadText := 'only-one';
    Repo.AppendEntry(TraceId, Row);
    BadThrown := False;
    Row.Kind := 'nope';
    try
      Repo.AppendEntry(TraceId, Row);
    except
      BadThrown := True;
    end;
    if not BadThrown then
      Fail('Invalid kind should raise');
    Repo.LoadEntries(TraceId, Rows);
    if Length(Rows) <> 1 then
      Fail('Invalid kind must not add a row');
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

function WorkspaceDbPath(const AWsId: string): string;
begin
  Result := TAppDatabase.ConfigRoot + 'workspaces' + PathDelim + AWsId + PathDelim +
    'workspace.db';
end;

procedure TestKnowledgeFts;
const
  WsId = 'test-ws-knowledge';
var
  DbPath: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    DbPath := WorkspaceDbPath(WsId);
    ProbeInsertSample(DbPath);
    if ProbeFtsCount(DbPath, 'alpha') <> 1 then
      Fail('FTS alpha count expected 1');
    ProbeUpdateChunkText(DbPath, 'chk1', 'beta');
    if ProbeFtsCount(DbPath, 'alpha') <> 0 then
      Fail('FTS alpha should be gone after update');
    if ProbeFtsCount(DbPath, 'beta') <> 1 then
      Fail('FTS beta count expected 1');
    ProbeDeleteChunk(DbPath, 'chk1');
    if ProbeFtsCount(DbPath, 'alpha') <> 0 then
      Fail('FTS alpha should be 0 after delete');
    if ProbeFtsCount(DbPath, 'beta') <> 0 then
      Fail('FTS beta should be 0 after delete');
    ProbeDeleteSource(DbPath, 'src1');
    if ProbeCountRows(DbPath, 'documents') <> 0 then
      Fail('documents should be empty after source delete');
    if ProbeCountRows(DbPath, 'chunks') <> 0 then
      Fail('chunks should be empty after source delete');
    if ProbeFtsCount(DbPath, 'beta') <> 0 then
      Fail('FTS beta should be 0 after cascade');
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
  TestSyntaxSchemes;
  TestWorkspaceSchema;
  TestKnowledgeFts;
  TestExecutionTraces;
  TestRejectBadWorkspaceIds;
  TAppDatabase.ClearConfigRootOverride;
  WriteLn('SQLite app database tests passed.');
end.