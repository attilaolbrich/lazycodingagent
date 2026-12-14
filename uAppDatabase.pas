unit uAppDatabase;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uRepositoryInterfaces, uEmbeddingProvider;

type
  TAppDatabaseScope = (adsGlobal, adsWorkspace);

  TAppDatabase = class
  private
    class function LazarusConfigDir: string;
    class function OpenDatabaseFile(const AFileName: string; AScope: TAppDatabaseScope): Pointer;
    class procedure CloseDatabaseHandle(var AHandle: Pointer);
    class procedure ApplyPragmas(ADb: Pointer);
    class procedure RunGlobalMigrations(ADb: Pointer);
    class procedure RunWorkspaceMigrations(ADb: Pointer);
    class function QuerySchemaVersion(ADb: Pointer): Integer;
    class function QueryTableExists(ADb: Pointer; const ATable: string): Boolean;
    class function QueryColumnExists(ADb: Pointer; const ATable, AColumn: string): Boolean;
    class function WorkspaceDbPath(const AWsId: string): string;
    class function SanitizeWorkspaceId(const AWsId: string): string;
  public
    class procedure SetConfigRootOverride(const AParentDir: string);
    class procedure ClearConfigRootOverride;
    class function ConfigRoot: string;
    class procedure OpenGlobal;
    class procedure CloseGlobal;
    class procedure OpenWorkspace(const AWsId: string);
    class procedure CloseWorkspace(const AWsId: string);
    class procedure CloseAll;
    class function GlobalSettings: IAppSettingsRepository;
    class function GlobalWorkspaceRegistry: IWorkspaceRegistryRepository;
    class function GlobalLlmSettings: ILlmSettingsRepository;
    class function GlobalPanelLayout: IPanelLayoutRepository;
    class function GlobalWebSearch: IWebSearchRepository;
    class function GlobalMcp: IMcpRepository;
    class function GlobalBrowserRead: IBrowserReadRepository;
    class function GlobalSyntaxSchemes: ISyntaxSchemeRepository;
    class function ChatSessions(const AWsId: string): IChatSessionRepository;
    class function ExecutionTraces(const AWsId: string): IExecutionTraceRepository;
    class function ExecutionPlans(const AWsId: string): IExecutionPlanRepository;
    class function KnowledgeStore(const AWsId: string): IKnowledgeStore;
    class function KnowledgeIndex(const AWsId: string): IKnowledgeIndexRepository;
    class function AgentRoles(const AWsId: string): IAgentRoleRepository;
    class function WorkflowArtifacts(const AWsId: string): IWorkflowArtifactRepository;
    class function GlobalBrain: IBrainMemoryRepository;
    class function WorkspaceBrain(const AWsId: string): IBrainMemoryRepository;
    class function IsGlobalOpen: Boolean;
    class function SchemaVersion(AScope: TAppDatabaseScope; const AWsId: string = ''): Integer;
    class function TableExists(AScope: TAppDatabaseScope; const AWsId, ATable: string): Boolean;
  end;

implementation

uses
  uSqlite3Embed, uSqliteAppSettingsRepository, uSqliteWorkspaceRegistryRepository,
  uSqliteLlmSettingsRepository, uSqlitePanelLayoutRepository, uSqliteWebSearchRepository,
  uSqliteMcpRepository, uSqliteBrowserReadRepository, uSqliteChatSessionRepository,
  uSqliteSyntaxSchemeRepository, uSqliteExecutionTraceRepository,
  uSqliteExecutionPlanRepository, uSqliteKnowledgeStore, uSqliteKnowledgeIndex,
  uSqliteAgentRoleRepository, uSqliteWorkflowArtifactRepository, uSqliteBrainRepository,
  uBuiltinSchemeJson;

const
  ENV_DATA_ROOT = 'LAZYCODINGAGENT_DATA_ROOT';

var
  GGlobalDb: Pointer = nil;
  GGlobalSettings: IAppSettingsRepository = nil;
  GWorkspaceDbs: TStringList = nil;
  GConfigRootOverride: string = '';

class procedure TAppDatabase.SetConfigRootOverride(const AParentDir: string);
begin
  GConfigRootOverride := IncludeTrailingPathDelimiter(ExpandFileName(AParentDir));
end;

class procedure TAppDatabase.ClearConfigRootOverride;
begin
  GConfigRootOverride := '';
end;

class function TAppDatabase.ConfigRoot: string;
var
  Root: string;
begin
  if GConfigRootOverride <> '' then
    Root := GConfigRootOverride
  else
  begin
    Root := SysUtils.GetEnvironmentVariable(ENV_DATA_ROOT);
    if Root <> '' then
      Root := IncludeTrailingPathDelimiter(ExpandFileName(Root))
    else
      Root := LazarusConfigDir;
  end;
  Result := Root + 'lazycodingagent' + PathDelim;
end;

class function TAppDatabase.LazarusConfigDir: string;
begin
  Result := IncludeTrailingPathDelimiter(GetAppConfigDir(False));
end;

class function TAppDatabase.SanitizeWorkspaceId(const AWsId: string): string;
var
  I: Integer;
  C: Char;
begin
  if AWsId = '' then
    raise Exception.Create('Workspace id is required');
  for I := 1 to Length(AWsId) do
  begin
    C := AWsId[I];
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then
      raise Exception.Create('Invalid workspace id');
  end;
  Result := AWsId;
end;

class function TAppDatabase.WorkspaceDbPath(const AWsId: string): string;
begin
  Result := ConfigRoot + 'workspaces' + PathDelim + SanitizeWorkspaceId(AWsId) + PathDelim + 'workspace.db';
end;

function SqliteCheck(const ACode: Integer; ADb: PSqlite3; const AContext: string): Integer;
begin
  if ACode <> SQLITE_OK then
    raise Exception.CreateFmt('%s: %s', [AContext, string(sqlite3_errmsg(ADb))]);
  Result := ACode;
end;

class procedure TAppDatabase.ApplyPragmas(ADb: Pointer);
var
  Db: PSqlite3;
  Err: PAnsiChar;
begin
  Db := PSqlite3(ADb);
  Err := nil;
  SqliteCheck(sqlite3_exec(Db, 'PRAGMA journal_mode=WAL;', nil, nil, @Err), Db, 'journal_mode');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(Db, 'PRAGMA foreign_keys=ON;', nil, nil, @Err), Db, 'foreign_keys');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(Db, 'PRAGMA busy_timeout=5000;', nil, nil, @Err), Db, 'busy_timeout');
  if Err <> nil then sqlite3_free(Err);
end;

procedure RecordMigration(ADb: PSqlite3; AVersion: Integer);
var
  Err: PAnsiChar;
  AppliedAt: AnsiString;
  Sql: AnsiString;
begin
  AppliedAt := AnsiString(FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now));
  Sql := AnsiString(Format('INSERT INTO schema_migrations(version, applied_at) VALUES(%d, ''%s'');',
    [AVersion, AppliedAt]));
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb, PAnsiChar(Sql), nil, nil, @Err), ADb, 'migration record');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateWorkspaceChatTables(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE sessions (' +
    '  id TEXT PRIMARY KEY,' +
    '  title TEXT NOT NULL,' +
    '  created_at TEXT NOT NULL,' +
    '  modified_at TEXT NOT NULL,' +
    '  archived INTEGER NOT NULL DEFAULT 0,' +
    '  archived_at TEXT,' +
    '  allow_modify_outside INTEGER NOT NULL DEFAULT 0,' +
    '  allow_browser_localhost INTEGER NOT NULL DEFAULT 0,' +
    '  allow_browser_interactive INTEGER NOT NULL DEFAULT 0,' +
    '  allow_browser_sensitive INTEGER NOT NULL DEFAULT 0' +
    ');', nil, nil, @Err), ADb, 'workspace sessions');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE messages (' +
    '  session_id TEXT NOT NULL,' +
    '  seq INTEGER NOT NULL,' +
    '  role TEXT NOT NULL,' +
    '  content TEXT NOT NULL,' +
    '  tool_call_id TEXT NOT NULL DEFAULT '''',' +
    '  tokens_used INTEGER NOT NULL DEFAULT 0,' +
    '  visual_summary TEXT NOT NULL DEFAULT '''',' +
    '  tool_calls_json TEXT NOT NULL DEFAULT ''[]'',' +
    '  attachments_json TEXT NOT NULL DEFAULT ''[]'',' +
    '  created_at TEXT NOT NULL,' +
    '  PRIMARY KEY (session_id, seq),' +
    '  FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace messages');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE session_prefs (' +
    '  key TEXT PRIMARY KEY,' +
    '  value TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'workspace session_prefs');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_messages_session ON messages(session_id);', nil, nil, @Err), ADb,
    'workspace idx_messages_session');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_sessions_archived ON sessions(archived);', nil, nil, @Err), ADb,
    'workspace idx_sessions_archived');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateWorkspaceExecutionTraceTables(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE execution_traces (' +
    '  id TEXT PRIMARY KEY,' +
    '  session_id TEXT NOT NULL DEFAULT '''',' +
    '  created_at TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'workspace execution_traces');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE execution_trace_entries (' +
    '  trace_id TEXT NOT NULL,' +
    '  seq INTEGER NOT NULL,' +
    '  kind TEXT NOT NULL CHECK (kind IN (''user_prompt'',''tool'',''assistant'',''llm_wire'')),' +
    '  created_at TEXT NOT NULL,' +
    '  summary_text TEXT NOT NULL DEFAULT '''',' +
    '  payload_text TEXT NOT NULL DEFAULT '''',' +
    '  tool_name TEXT NOT NULL DEFAULT '''',' +
    '  tool_args_json TEXT NOT NULL DEFAULT '''',' +
    '  tool_output_json TEXT NOT NULL DEFAULT '''',' +
    '  tool_success INTEGER NOT NULL DEFAULT 0,' +
    '  step INTEGER NOT NULL DEFAULT 0,' +
    '  max_steps INTEGER NOT NULL DEFAULT 0,' +
    '  PRIMARY KEY (trace_id, seq),' +
    '  FOREIGN KEY (trace_id) REFERENCES execution_traces(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace execution_trace_entries');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_trace_entries_trace ON execution_trace_entries(trace_id, seq);', nil, nil, @Err), ADb,
    'workspace idx_trace_entries_trace');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_traces_session ON execution_traces(session_id);', nil, nil, @Err), ADb,
    'workspace idx_traces_session');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateWorkspaceExecutionPlanTables(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE execution_plans (' +
    '  id TEXT PRIMARY KEY,' +
    '  title TEXT NOT NULL,' +
    '  markdown_dir TEXT NOT NULL,' +
    '  revision INTEGER NOT NULL DEFAULT 1,' +
    '  updated_at TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'workspace execution_plans');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE execution_tasks (' +
    '  plan_id TEXT NOT NULL,' +
    '  task_id TEXT NOT NULL,' +
    '  display_order INTEGER NOT NULL,' +
    '  title TEXT NOT NULL,' +
    '  status TEXT NOT NULL CHECK (status IN (' +
    '    ''pending'',''running'',''blocked'',''awaiting_review'',''completed'',''failed'')),' +
    '  depends_on_json TEXT NOT NULL DEFAULT ''[]'',' +
    '  approval_status TEXT NOT NULL DEFAULT ''none''' +
    '    CHECK (approval_status IN (''none'',''pending'',''approved'')),' +
    '  evidence_trace_id TEXT NOT NULL DEFAULT '''',' +
    '  verification_passed INTEGER NOT NULL DEFAULT 0,' +
    '  blocker TEXT NOT NULL DEFAULT '''',' +
    '  PRIMARY KEY (plan_id, task_id),' +
    '  FOREIGN KEY (plan_id) REFERENCES execution_plans(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace execution_tasks');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_tasks_plan_order ON execution_tasks(plan_id, display_order);', nil,
    nil, @Err), ADb, 'workspace idx_tasks_plan_order');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateWorkspaceKnowledgeTables(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE knowledge_sources (' +
    '  id TEXT PRIMARY KEY,' +
    '  kind TEXT NOT NULL,' +
    '  uri TEXT NOT NULL,' +
    '  config_json TEXT NOT NULL DEFAULT ''{}'',' +
    '  enabled INTEGER NOT NULL DEFAULT 1,' +
    '  updated_at TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'workspace knowledge_sources');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE documents (' +
    '  id TEXT PRIMARY KEY,' +
    '  source_id TEXT NOT NULL,' +
    '  title TEXT NOT NULL,' +
    '  loc TEXT NOT NULL,' +
    '  content_hash TEXT NOT NULL,' +
    '  fetched_at TEXT NOT NULL,' +
    '  FOREIGN KEY (source_id) REFERENCES knowledge_sources(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace documents');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE chunks (' +
    '  id TEXT PRIMARY KEY,' +
    '  document_id TEXT NOT NULL,' +
    '  chunk_index INTEGER NOT NULL,' +
    '  text TEXT NOT NULL,' +
    '  loc_detail TEXT NOT NULL DEFAULT '''',' +
    '  content_hash TEXT NOT NULL,' +
    '  FOREIGN KEY (document_id) REFERENCES documents(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace chunks');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_chunks_document ON chunks(document_id, chunk_index);', nil,
    nil, @Err), ADb, 'workspace idx_chunks_document');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_documents_source ON documents(source_id);', nil, nil, @Err), ADb,
    'workspace idx_documents_source');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE VIRTUAL TABLE chunks_fts USING fts5(' +
    '  text,' +
    '  content=''chunks'',' +
    '  content_rowid=''rowid''' +
    ');', nil, nil, @Err), ADb, 'workspace chunks_fts');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TRIGGER chunks_ai AFTER INSERT ON chunks BEGIN ' +
    'INSERT INTO chunks_fts(rowid, text) VALUES (new.rowid, new.text); END;',
    nil, nil, @Err), ADb, 'workspace chunks_ai');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TRIGGER chunks_ad AFTER DELETE ON chunks BEGIN ' +
    'INSERT INTO chunks_fts(chunks_fts, rowid, text) VALUES(''delete'', old.rowid, old.text); END;',
    nil, nil, @Err), ADb, 'workspace chunks_ad');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TRIGGER chunks_au AFTER UPDATE ON chunks BEGIN ' +
    'INSERT INTO chunks_fts(chunks_fts, rowid, text) VALUES(''delete'', old.rowid, old.text); ' +
    'INSERT INTO chunks_fts(rowid, text) VALUES (new.rowid, new.text); END;',
    nil, nil, @Err), ADb, 'workspace chunks_au');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE chunk_embeddings (' +
    '  chunk_id TEXT PRIMARY KEY,' +
    '  model_id TEXT NOT NULL,' +
    '  dim INTEGER NOT NULL,' +
    '  normalized INTEGER NOT NULL DEFAULT 1,' +
    '  embedding_blob BLOB NOT NULL,' +
    '  FOREIGN KEY (chunk_id) REFERENCES chunks(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace chunk_embeddings');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE ingest_jobs (' +
    '  id TEXT PRIMARY KEY,' +
    '  source_id TEXT,' +
    '  status TEXT NOT NULL,' +
    '  cursor_json TEXT NOT NULL DEFAULT ''{}'',' +
    '  error_message TEXT NOT NULL DEFAULT '''',' +
    '  cancelled INTEGER NOT NULL DEFAULT 0,' +
    '  updated_at TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'workspace ingest_jobs');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateWorkspaceAgentRoleTables(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE agent_roles (' +
    '  id TEXT PRIMARY KEY,' +
    '  name TEXT NOT NULL,' +
    '  instructions TEXT NOT NULL DEFAULT '''',' +
    '  model_id TEXT NOT NULL DEFAULT '''',' +
    '  tools_json TEXT NOT NULL DEFAULT ''[]'',' +
    '  allow_write INTEGER NOT NULL DEFAULT 0,' +
    '  max_steps INTEGER NOT NULL DEFAULT 20,' +
    '  max_retries INTEGER NOT NULL DEFAULT 3,' +
    '  updated_at TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'workspace agent_roles');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecSeedWorkspaceAgentRoles(ADb: PSqlite3);
const
  TS = '2026-01-01T00:00:00Z';
  READ_TOOLS =
    '["read_file","search_knowledge","get_document","list_knowledge_sources"]';
  CODER_TOOLS =
    '["read_file","search_knowledge","get_document","list_knowledge_sources",' +
    '"write_file","edit_file","apply_patch","shell","create_plan_file"]';
var
  Err: PAnsiChar;
  Sql: AnsiString;
begin
  Err := nil;
  Sql := AnsiString(
    'INSERT OR IGNORE INTO agent_roles(id, name, instructions, model_id, tools_json, ' +
    'allow_write, max_steps, max_retries, updated_at) VALUES ' +
    '(''role-reviewer'', ''Reviewer'', ''Read and review workspace sources.'', '''', ''' +
    READ_TOOLS + ''', 0, 20, 3, ''' + TS + ''');');
  SqliteCheck(sqlite3_exec(ADb, PAnsiChar(Sql), nil, nil, @Err), ADb, 'seed role-reviewer');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  Sql := AnsiString(
    'INSERT OR IGNORE INTO agent_roles(id, name, instructions, model_id, tools_json, ' +
    'allow_write, max_steps, max_retries, updated_at) VALUES ' +
    '(''role-planner'', ''Planner'', ''Plan work using read-only tools.'', '''', ''' +
    READ_TOOLS + ''', 0, 20, 3, ''' + TS + ''');');
  SqliteCheck(sqlite3_exec(ADb, PAnsiChar(Sql), nil, nil, @Err), ADb, 'seed role-planner');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  Sql := AnsiString(
    'INSERT OR IGNORE INTO agent_roles(id, name, instructions, model_id, tools_json, ' +
    'allow_write, max_steps, max_retries, updated_at) VALUES ' +
    '(''role-coder'', ''Coder'', ''Implement approved changes in the workspace.'', '''', ''' +
    CODER_TOOLS + ''', 1, 20, 3, ''' + TS + ''');');
  SqliteCheck(sqlite3_exec(ADb, PAnsiChar(Sql), nil, nil, @Err), ADb, 'seed role-coder');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateWorkspaceWorkflowArtifactTables(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE workflow_artifacts (' +
    '  id TEXT PRIMARY KEY,' +
    '  plan_id TEXT NOT NULL,' +
    '  task_id TEXT NOT NULL,' +
    '  stage TEXT NOT NULL CHECK (stage IN (''plan'',''implementation'',''review'')),' +
    '  body TEXT NOT NULL,' +
    '  trace_id TEXT NOT NULL DEFAULT '''',' +
    '  created_at TEXT NOT NULL,' +
    '  FOREIGN KEY (plan_id) REFERENCES execution_plans(id) ON DELETE CASCADE' +
    ');', nil, nil, @Err), ADb, 'workspace workflow_artifacts');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX idx_artifacts_task ON workflow_artifacts(plan_id, task_id, created_at);',
    nil, nil, @Err), ADb, 'workspace idx_artifacts_task');
  if Err <> nil then sqlite3_free(Err);
end;

procedure ExecCreateBrainMemoriesTable(ADb: PSqlite3);
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE TABLE IF NOT EXISTS brain_memories (' +
    '  id TEXT PRIMARY KEY,' +
    '  scope TEXT NOT NULL CHECK (scope IN (''workspace'',''user'')),' +
    '  mem_type TEXT NOT NULL CHECK (mem_type IN (''episodic'',''semantic'',''procedural'')),' +
    '  body TEXT NOT NULL,' +
    '  evidence_trace_id TEXT NOT NULL DEFAULT '''',' +
    '  confidence REAL NOT NULL DEFAULT 0,' +
    '  status TEXT NOT NULL CHECK (status IN (''candidate'',''approved'',''rejected'',''superseded'')),' +
    '  supersedes_id TEXT NOT NULL DEFAULT '''',' +
    '  created_at TEXT NOT NULL,' +
    '  updated_at TEXT NOT NULL' +
    ');', nil, nil, @Err), ADb, 'brain_memories');
  if Err <> nil then sqlite3_free(Err);
  Err := nil;
  SqliteCheck(sqlite3_exec(ADb,
    'CREATE INDEX IF NOT EXISTS idx_brain_status ON brain_memories(status, mem_type);',
    nil, nil, @Err), ADb, 'idx_brain_status');
  if Err <> nil then sqlite3_free(Err);
end;

class procedure TAppDatabase.RunGlobalMigrations(ADb: Pointer);
var
  Db: PSqlite3;
  Ver: Integer;
  Err: PAnsiChar;
  Stmt: PSqlite3Stmt;
  SeedJson: AnsiString;
  RC: Integer;
begin
  Db := PSqlite3(ADb);
  Ver := QuerySchemaVersion(ADb);
  if Ver < 1 then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE schema_migrations (' +
      '  version INTEGER PRIMARY KEY,' +
      '  applied_at TEXT NOT NULL' +
      ');', nil, nil, @Err), Db, 'migration v1 schema_migrations');
    if Err <> nil then sqlite3_free(Err);
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE app_settings (' +
      '  key TEXT PRIMARY KEY,' +
      '  value TEXT NOT NULL,' +
      '  type TEXT NOT NULL CHECK (type IN (''string'',''int'',''float'',''bool''))' +
      ');', nil, nil, @Err), Db, 'migration v1 app_settings');
    if Err <> nil then sqlite3_free(Err);
    RecordMigration(Db, 1);
    Ver := 1;
  end;
  if Ver < 2 then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE workspaces (' +
      '  id TEXT PRIMARY KEY,' +
      '  display_name TEXT NOT NULL,' +
      '  folder_path TEXT NOT NULL UNIQUE,' +
      '  last_session_id TEXT NOT NULL DEFAULT '''',' +
      '  sort_order INTEGER NOT NULL DEFAULT 0' +
      ');', nil, nil, @Err), Db, 'migration v2 workspaces');
    if Err <> nil then sqlite3_free(Err);
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE llm_providers (' +
      '  provider_ord INTEGER PRIMARY KEY,' +
      '  api_key TEXT NOT NULL DEFAULT '''',' +
      '  base_url TEXT NOT NULL DEFAULT ''''' +
      ');', nil, nil, @Err), Db, 'migration v2 llm_providers');
    if Err <> nil then sqlite3_free(Err);
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE saved_models (' +
      '  provider_ord INTEGER NOT NULL,' +
      '  seq INTEGER NOT NULL,' +
      '  model_id TEXT NOT NULL,' +
      '  display_name TEXT NOT NULL,' +
      '  PRIMARY KEY (provider_ord, seq)' +
      ');', nil, nil, @Err), Db, 'migration v2 saved_models');
    if Err <> nil then sqlite3_free(Err);
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE panel_layout (' +
      '  panel_ord INTEGER PRIMARY KEY,' +
      '  visible INTEGER NOT NULL,' +
      '  floating INTEGER NOT NULL,' +
      '  left_pos INTEGER NOT NULL,' +
      '  top_pos INTEGER NOT NULL,' +
      '  width INTEGER NOT NULL,' +
      '  height INTEGER NOT NULL,' +
      '  docked_height INTEGER NOT NULL DEFAULT 0' +
      ');', nil, nil, @Err), Db, 'migration v2 panel_layout');
    if Err <> nil then sqlite3_free(Err);
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE web_search_connections (' +
      '  id TEXT PRIMARY KEY,' +
      '  name TEXT NOT NULL,' +
      '  provider TEXT NOT NULL,' +
      '  enabled INTEGER NOT NULL,' +
      '  priority INTEGER NOT NULL,' +
      '  timeout_ms INTEGER NOT NULL,' +
      '  instance_url TEXT NOT NULL DEFAULT '''',' +
      '  tavily_search_depth TEXT NOT NULL DEFAULT ''basic'',' +
      '  custom_header_name TEXT NOT NULL DEFAULT '''',' +
      '  custom_header_value TEXT NOT NULL DEFAULT '''',' +
      '  api_key TEXT NOT NULL DEFAULT ''''' +
      ');', nil, nil, @Err), Db, 'migration v2 web_search_connections');
    if Err <> nil then sqlite3_free(Err);
    RecordMigration(Db, 2);
    Ver := 2;
  end;
  if Ver < 3 then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db,
      'CREATE TABLE mcp_connections (' +
      '  id TEXT PRIMARY KEY,' +
      '  name TEXT NOT NULL UNIQUE,' +
      '  enabled INTEGER NOT NULL DEFAULT 1,' +
      '  transport TEXT NOT NULL DEFAULT ''http'',' +
      '  url TEXT NOT NULL DEFAULT '''',' +
      '  bearer_token TEXT NOT NULL DEFAULT '''',' +
      '  command TEXT NOT NULL DEFAULT '''',' +
      '  args_json TEXT NOT NULL DEFAULT ''[]'',' +
      '  cwd TEXT NOT NULL DEFAULT '''',' +
      '  timeout_ms INTEGER NOT NULL DEFAULT 30000' +
      ');', nil, nil, @Err), Db, 'migration v3 mcp_connections');
    if Err <> nil then sqlite3_free(Err);
    RecordMigration(Db, 3);
    Ver := 3;
  end;
  if Ver < 4 then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db, 'migration v4 begin');
    if Err <> nil then sqlite3_free(Err);
    try
      Err := nil;
      SqliteCheck(sqlite3_exec(Db,
        'CREATE TABLE syntax_schemes (' +
        '  id TEXT PRIMARY KEY,' +
        '  name TEXT NOT NULL,' +
        '  built_in INTEGER NOT NULL DEFAULT 0,' +
        '  json_body TEXT NOT NULL,' +
        '  updated_at TEXT NOT NULL' +
        ');', nil, nil, @Err), Db, 'migration v4 syntax_schemes');
      if Err <> nil then sqlite3_free(Err);
      SeedJson := AnsiString(BuiltinSchemeJson);
      SqliteCheck(sqlite3_prepare_v2(Db,
        'INSERT INTO syntax_schemes(id, name, built_in, json_body, updated_at) VALUES(?1,?2,?3,?4,?5)',
        -1, @Stmt, nil), Db, 'prepare migration v4 seed');
      try
        SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString('builtin-generic')), -1, SQLITE_TRANSIENT),
          Db, 'bind seed id');
        SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString('Generic C-like')), -1, SQLITE_TRANSIENT),
          Db, 'bind seed name');
        SqliteCheck(sqlite3_bind_int(Stmt, 3, 1), Db, 'bind seed built_in');
        SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(SeedJson), -1, SQLITE_TRANSIENT), Db, 'bind seed json');
        SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString('2026-01-01T00:00:00')), -1, SQLITE_TRANSIENT),
          Db, 'bind seed updated');
        RC := sqlite3_step(Stmt);
        if RC <> SQLITE_DONE then
          SqliteCheck(RC, Db, 'step migration v4 seed');
      finally
        sqlite3_finalize(Stmt);
      end;
      RecordMigration(Db, 4);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db, 'migration v4 commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
    Ver := 4;
  end;
  Ver := QuerySchemaVersion(ADb);
  if Ver < 5 then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db, 'migration v5 begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateBrainMemoriesTable(Db);
      RecordMigration(Db, 5);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db, 'migration v5 commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
end;

class procedure TAppDatabase.RunWorkspaceMigrations(ADb: Pointer);
var
  Db: PSqlite3;
  Ver: Integer;
  NextVer: Integer;
  Err: PAnsiChar;
begin
  Db := PSqlite3(ADb);
  Ver := QuerySchemaVersion(ADb);
  if Ver < 1 then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db, 'workspace migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      Err := nil;
      SqliteCheck(sqlite3_exec(Db,
        'CREATE TABLE schema_migrations (' +
        '  version INTEGER PRIMARY KEY,' +
        '  applied_at TEXT NOT NULL' +
        ');', nil, nil, @Err), Db, 'workspace migration schema_migrations');
      if Err <> nil then sqlite3_free(Err);
      ExecCreateWorkspaceChatTables(Db);
      RecordMigration(Db, 1);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db, 'workspace migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
    Ver := 1;
  end;
  if (Ver > 0) and (not QueryTableExists(ADb, 'sessions')) then
  begin
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db, 'workspace repair begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateWorkspaceChatTables(Db);
      RecordMigration(Db, Ver + 1);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db, 'workspace repair commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryTableExists(ADb, 'execution_traces') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db, 'workspace trace migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateWorkspaceExecutionTraceTables(Db);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db, 'workspace trace migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryTableExists(ADb, 'execution_plans') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db,
      'workspace execution plan migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateWorkspaceExecutionPlanTables(Db);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db,
        'workspace execution plan migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryTableExists(ADb, 'knowledge_sources') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db,
      'workspace knowledge migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateWorkspaceKnowledgeTables(Db);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db,
        'workspace knowledge migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryTableExists(ADb, 'agent_roles') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db,
      'workspace agent role migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateWorkspaceAgentRoleTables(Db);
      ExecSeedWorkspaceAgentRoles(Db);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db,
        'workspace agent role migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryTableExists(ADb, 'workflow_artifacts') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db,
      'workspace workflow artifact migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateWorkspaceWorkflowArtifactTables(Db);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db,
        'workspace workflow artifact migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryColumnExists(ADb, 'execution_trace_entries', 'agent_role_id') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db,
      'workspace trace context migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      Err := nil;
      SqliteCheck(sqlite3_exec(Db,
        'ALTER TABLE execution_trace_entries ADD COLUMN agent_role_id TEXT NOT NULL DEFAULT ''''',
        nil, nil, @Err), Db, 'alter trace agent_role_id');
      if Err <> nil then sqlite3_free(Err);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db,
        'ALTER TABLE execution_trace_entries ADD COLUMN stage TEXT NOT NULL DEFAULT ''''',
        nil, nil, @Err), Db, 'alter trace stage');
      if Err <> nil then sqlite3_free(Err);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db,
        'ALTER TABLE execution_trace_entries ADD COLUMN plan_revision INTEGER NOT NULL DEFAULT 0',
        nil, nil, @Err), Db, 'alter trace plan_revision');
      if Err <> nil then sqlite3_free(Err);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db,
        'workspace trace context migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
  if not QueryTableExists(ADb, 'brain_memories') then
  begin
    NextVer := QuerySchemaVersion(ADb) + 1;
    Err := nil;
    SqliteCheck(sqlite3_exec(Db, 'BEGIN IMMEDIATE;', nil, nil, @Err), Db,
      'workspace brain migration begin');
    if Err <> nil then sqlite3_free(Err);
    try
      ExecCreateBrainMemoriesTable(Db);
      RecordMigration(Db, NextVer);
      Err := nil;
      SqliteCheck(sqlite3_exec(Db, 'COMMIT;', nil, nil, @Err), Db,
        'workspace brain migration commit');
      if Err <> nil then sqlite3_free(Err);
    except
      Err := nil;
      sqlite3_exec(Db, 'ROLLBACK;', nil, nil, @Err);
      if Err <> nil then sqlite3_free(Err);
      raise;
    end;
  end;
end;

class function TAppDatabase.QueryTableExists(ADb: Pointer; const ATable: string): Boolean;
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
  RC: Integer;
  NameUtf8: UTF8String;
begin
  Result := False;
  if (ADb = nil) or (ATable = '') then
    Exit;
  Db := PSqlite3(ADb);
  RC := sqlite3_prepare_v2(Db,
    'SELECT 1 FROM sqlite_master WHERE type=''table'' AND name=?1', -1, @Stmt, nil);
  SqliteCheck(RC, Db, 'prepare table exists');
  try
    NameUtf8 := UTF8Encode(ATable);
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(NameUtf8), -1, SQLITE_TRANSIENT), Db,
      'bind table exists');
    RC := sqlite3_step(Stmt);
    Result := RC = SQLITE_ROW;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

class function TAppDatabase.QueryColumnExists(ADb: Pointer; const ATable,
  AColumn: string): Boolean;
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
  RC: Integer;
  TableUtf8, ColUtf8: UTF8String;
begin
  Result := False;
  if (ADb = nil) or (ATable = '') or (AColumn = '') then
    Exit;
  Db := PSqlite3(ADb);
  RC := sqlite3_prepare_v2(Db,
    'SELECT 1 FROM pragma_table_info(?1) WHERE name=?2', -1, @Stmt, nil);
  SqliteCheck(RC, Db, 'prepare column exists');
  try
    TableUtf8 := UTF8Encode(ATable);
    ColUtf8 := UTF8Encode(AColumn);
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(TableUtf8), -1, SQLITE_TRANSIENT), Db,
      'bind column table');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(ColUtf8), -1, SQLITE_TRANSIENT), Db,
      'bind column name');
    RC := sqlite3_step(Stmt);
    Result := RC = SQLITE_ROW;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

class function TAppDatabase.QuerySchemaVersion(ADb: Pointer): Integer;
var
  Db: PSqlite3;
  Stmt: PSqlite3Stmt;
  RC: Integer;
begin
  Result := 0;
  Db := PSqlite3(ADb);
  RC := sqlite3_prepare_v2(Db, 'SELECT MAX(version) FROM schema_migrations', -1, @Stmt, nil);
  if RC = SQLITE_ERROR then
    Exit(0);
  SqliteCheck(RC, Db, 'prepare schema version');
  try
    RC := sqlite3_step(Stmt);
    if RC = SQLITE_ROW then
      Result := sqlite3_column_int(Stmt, 0);
  finally
    sqlite3_finalize(Stmt);
  end;
end;

class function TAppDatabase.OpenDatabaseFile(const AFileName: string; AScope: TAppDatabaseScope): Pointer;
var
  Db: PSqlite3;
  Dir: string;
  Path: AnsiString;
begin
  Dir := ExtractFilePath(AFileName);
  if (Dir <> '') and not DirectoryExists(Dir) then
    ForceDirectories(Dir);
  Path := AnsiString(AFileName);
  SqliteCheck(sqlite3_open_v2(PAnsiChar(Path), @Db, SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE, nil), Db, 'sqlite3_open');
  try
    ApplyPragmas(Db);
    case AScope of
      adsGlobal: RunGlobalMigrations(Db);
      adsWorkspace: RunWorkspaceMigrations(Db);
    end;
  except
    sqlite3_close(Db);
    raise;
  end;
  Result := Db;
end;

class procedure TAppDatabase.CloseDatabaseHandle(var AHandle: Pointer);
begin
  if AHandle = nil then
    Exit;
  sqlite3_close(PSqlite3(AHandle));
  AHandle := nil;
end;

class procedure TAppDatabase.OpenGlobal;
var
  Path: string;
begin
  if GGlobalDb <> nil then
    Exit;
  Path := ConfigRoot + 'global.db';
  GGlobalDb := OpenDatabaseFile(Path, adsGlobal);
  GGlobalSettings := TSqliteAppSettingsRepository.Create(PSqlite3(GGlobalDb));
end;

class procedure TAppDatabase.CloseGlobal;
begin
  GGlobalSettings := nil;
  CloseDatabaseHandle(GGlobalDb);
end;

class procedure TAppDatabase.OpenWorkspace(const AWsId: string);
var
  Id: string;
  Idx: Integer;
  Path: string;
  Db: Pointer;
begin
  Id := SanitizeWorkspaceId(AWsId);
  if GWorkspaceDbs = nil then
  begin
    GWorkspaceDbs := TStringList.Create;
    GWorkspaceDbs.Sorted := True;
    GWorkspaceDbs.Duplicates := dupError;
  end;
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx >= 0 then
    Exit;
  Path := WorkspaceDbPath(Id);
  Db := OpenDatabaseFile(Path, adsWorkspace);
  GWorkspaceDbs.AddObject(Id, TObject(Db));
end;

class procedure TAppDatabase.CloseWorkspace(const AWsId: string);
var
  Id: string;
  Idx: Integer;
  Db: Pointer;
begin
  if GWorkspaceDbs = nil then
    Exit;
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    Exit;
  Db := Pointer(GWorkspaceDbs.Objects[Idx]);
  GWorkspaceDbs.Delete(Idx);
  CloseDatabaseHandle(Db);
end;

class procedure TAppDatabase.CloseAll;
var
  I: Integer;
  Db: Pointer;
begin
  CloseGlobal;
  if GWorkspaceDbs = nil then
    Exit;
  for I := GWorkspaceDbs.Count - 1 downto 0 do
  begin
    Db := Pointer(GWorkspaceDbs.Objects[I]);
    CloseDatabaseHandle(Db);
  end;
  FreeAndNil(GWorkspaceDbs);
end;

class function TAppDatabase.IsGlobalOpen: Boolean;
begin
  Result := GGlobalDb <> nil;
end;

class function TAppDatabase.GlobalSettings: IAppSettingsRepository;
begin
  if GGlobalSettings = nil then
    raise Exception.Create('Global database is not open');
  Result := GGlobalSettings;
end;

class function TAppDatabase.GlobalWorkspaceRegistry: IWorkspaceRegistryRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteWorkspaceRegistryRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.GlobalLlmSettings: ILlmSettingsRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteLlmSettingsRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.GlobalPanelLayout: IPanelLayoutRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqlitePanelLayoutRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.GlobalWebSearch: IWebSearchRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteWebSearchRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.GlobalMcp: IMcpRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteMcpRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.GlobalBrowserRead: IBrowserReadRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteBrowserReadRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.GlobalSyntaxSchemes: ISyntaxSchemeRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteSyntaxSchemeRepository.Create(PSqlite3(GGlobalDb));
end;

class function TAppDatabase.ChatSessions(const AWsId: string): IChatSessionRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteChatSessionRepository.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.ExecutionTraces(const AWsId: string): IExecutionTraceRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteExecutionTraceRepository.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.ExecutionPlans(const AWsId: string): IExecutionPlanRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteExecutionPlanRepository.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.KnowledgeStore(const AWsId: string): IKnowledgeStore;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteKnowledgeStore.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.KnowledgeIndex(const AWsId: string): IKnowledgeIndexRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteKnowledgeIndex.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.AgentRoles(const AWsId: string): IAgentRoleRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteAgentRoleRepository.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.WorkflowArtifacts(const AWsId: string): IWorkflowArtifactRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteWorkflowArtifactRepository.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])));
end;

class function TAppDatabase.GlobalBrain: IBrainMemoryRepository;
begin
  if GGlobalDb = nil then
    raise Exception.Create('Global database is not open');
  Result := TSqliteBrainRepository.Create(PSqlite3(GGlobalDb), 'user');
end;

class function TAppDatabase.WorkspaceBrain(const AWsId: string): IBrainMemoryRepository;
var
  Id: string;
  Idx: Integer;
begin
  if GWorkspaceDbs = nil then
    raise Exception.Create('Workspace database is not open');
  Id := SanitizeWorkspaceId(AWsId);
  Idx := GWorkspaceDbs.IndexOf(Id);
  if Idx < 0 then
    raise Exception.Create('Workspace database is not open: ' + Id);
  Result := TSqliteBrainRepository.Create(PSqlite3(Pointer(GWorkspaceDbs.Objects[Idx])),
    'workspace');
end;

class function TAppDatabase.SchemaVersion(AScope: TAppDatabaseScope; const AWsId: string): Integer;
var
  Idx: Integer;
begin
  case AScope of
    adsGlobal:
      begin
        if GGlobalDb = nil then
          raise Exception.Create('Global database is not open');
        Result := QuerySchemaVersion(GGlobalDb);
      end;
    adsWorkspace:
      begin
        if GWorkspaceDbs = nil then
          raise Exception.Create('Workspace database is not open');
        Idx := GWorkspaceDbs.IndexOf(SanitizeWorkspaceId(AWsId));
        if Idx < 0 then
          raise Exception.Create('Workspace database is not open');
        Result := QuerySchemaVersion(Pointer(GWorkspaceDbs.Objects[Idx]));
      end;
  end;
end;

class function TAppDatabase.TableExists(AScope: TAppDatabaseScope; const AWsId, ATable: string): Boolean;
var
  Idx: Integer;
begin
  Result := False;
  case AScope of
    adsGlobal:
      begin
        if GGlobalDb = nil then
          Exit;
        Result := QueryTableExists(GGlobalDb, ATable);
      end;
    adsWorkspace:
      begin
        if GWorkspaceDbs = nil then
          Exit;
        Idx := GWorkspaceDbs.IndexOf(SanitizeWorkspaceId(AWsId));
        if Idx < 0 then
          Exit;
        Result := QueryTableExists(Pointer(GWorkspaceDbs.Objects[Idx]), ATable);
      end;
  end;
end;

finalization
  TAppDatabase.CloseAll;

end.
