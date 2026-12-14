unit uSqliteChatSessionRepository;

{$mode ObjFPC}{$H+}

interface

uses
  uRepositoryInterfaces, uSqlite3Embed, uAgentTypes;

type
  TSqliteChatSessionRepository = class(TInterfacedObject, IChatSessionRepository)
  private
    FDb: PSqlite3;
    procedure ExecRollback;
  public
    constructor Create(ADb: PSqlite3);
    procedure ListSessions(out ARows: TChatSessionRows);
    function FindSession(const ASessionId: string; out ARow: TChatSessionRow): Boolean;
    procedure UpsertSession(const ARow: TChatSessionRow);
    procedure DeleteSession(const ASessionId: string);
    procedure DeleteAllSessions;
    procedure LoadMessages(const ASessionId: string; out AMessages: TChatMessageArray);
    procedure ReplaceMessages(const ASessionId: string; const AMessages: TChatMessageArray);
    function GetPref(const AKey: string): string;
    procedure SetPref(const AKey, AValue: string);
  end;

implementation

uses
  SysUtils, uSqliteCheck, uChatMessageJson;

function ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
var
  P: PAnsiChar;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P <> nil then
    Result := string(P)
  else
    Result := '';
end;

function SqlBool(AValue: Integer): Boolean;
begin
  Result := AValue <> 0;
end;

constructor TSqliteChatSessionRepository.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteChatSessionRepository requires an open database');
  FDb := ADb;
end;

procedure TSqliteChatSessionRepository.ExecRollback;
var
  Err: PAnsiChar;
begin
  Err := nil;
  sqlite3_exec(FDb, 'ROLLBACK;', nil, nil, @Err);
  if Err <> nil then
    sqlite3_free(Err);
end;

procedure ReadSessionRow(AStmt: PSqlite3Stmt; out ARow: TChatSessionRow);
begin
  ARow.Id := ColumnText(AStmt, 0);
  ARow.Title := ColumnText(AStmt, 1);
  ARow.CreatedAt := ColumnText(AStmt, 2);
  ARow.ModifiedAt := ColumnText(AStmt, 3);
  ARow.Archived := SqlBool(sqlite3_column_int(AStmt, 4));
  ARow.ArchivedAt := ColumnText(AStmt, 5);
  ARow.AllowModifyOutside := SqlBool(sqlite3_column_int(AStmt, 6));
  ARow.AllowBrowserLocalhost := SqlBool(sqlite3_column_int(AStmt, 7));
  ARow.AllowBrowserInteractive := SqlBool(sqlite3_column_int(AStmt, 8));
  ARow.AllowBrowserSensitive := SqlBool(sqlite3_column_int(AStmt, 9));
end;

procedure TSqliteChatSessionRepository.ListSessions(out ARows: TChatSessionRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(ARows, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, title, created_at, modified_at, archived, archived_at, ' +
    'allow_modify_outside, allow_browser_localhost, allow_browser_interactive, allow_browser_sensitive ' +
  'FROM sessions ORDER BY modified_at DESC, id',
    -1, @Stmt, nil), FDb, 'prepare list sessions');
  try
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do
    begin
      SetLength(ARows, N + 1);
      ReadSessionRow(Stmt, ARows[N]);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteChatSessionRepository.FindSession(const ASessionId: string; out ARow: TChatSessionRow): Boolean;
var
  Stmt: PSqlite3Stmt;
  RC: Integer;
begin
  Result := False;
  FillChar(ARow, SizeOf(ARow), 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, title, created_at, modified_at, archived, archived_at, ' +
    'allow_modify_outside, allow_browser_localhost, allow_browser_interactive, allow_browser_sensitive ' +
    'FROM sessions WHERE id = ?1',
    -1, @Stmt, nil), FDb, 'prepare find session');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind session id');
    RC := sqlite3_step(Stmt);
    if RC = SQLITE_ROW then
    begin
      ReadSessionRow(Stmt, ARow);
      Result := True;
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteChatSessionRepository.UpsertSession(const ARow: TChatSessionRow);
var
  Stmt: PSqlite3Stmt;
  ArchInt: Integer;
begin
  ArchInt := Ord(ARow.Archived);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO sessions(id, title, created_at, modified_at, archived, archived_at, ' +
    'allow_modify_outside, allow_browser_localhost, allow_browser_interactive, allow_browser_sensitive) ' +
    'VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10) ' +
    'ON CONFLICT(id) DO UPDATE SET ' +
    'title=excluded.title, modified_at=excluded.modified_at, archived=excluded.archived, ' +
    'archived_at=excluded.archived_at, allow_modify_outside=excluded.allow_modify_outside, ' +
    'allow_browser_localhost=excluded.allow_browser_localhost, ' +
    'allow_browser_interactive=excluded.allow_browser_interactive, ' +
    'allow_browser_sensitive=excluded.allow_browser_sensitive',
    -1, @Stmt, nil), FDb, 'prepare upsert session');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ARow.Id)), -1, SQLITE_TRANSIENT), FDb, 'bind id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ARow.Title)), -1, SQLITE_TRANSIENT), FDb, 'bind title');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(ARow.CreatedAt)), -1, SQLITE_TRANSIENT), FDb, 'bind created');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(ARow.ModifiedAt)), -1, SQLITE_TRANSIENT), FDb, 'bind modified');
    SqliteCheck(sqlite3_bind_int(Stmt, 5, ArchInt), FDb, 'bind archived');
    SqliteCheck(sqlite3_bind_text(Stmt, 6, PAnsiChar(AnsiString(ARow.ArchivedAt)), -1, SQLITE_TRANSIENT),
      FDb, 'bind archived_at');
    SqliteCheck(sqlite3_bind_int(Stmt, 7, Ord(ARow.AllowModifyOutside)), FDb, 'bind allow_modify');
    SqliteCheck(sqlite3_bind_int(Stmt, 8, Ord(ARow.AllowBrowserLocalhost)), FDb, 'bind allow_localhost');
    SqliteCheck(sqlite3_bind_int(Stmt, 9, Ord(ARow.AllowBrowserInteractive)), FDb, 'bind allow_interactive');
    SqliteCheck(sqlite3_bind_int(Stmt, 10, Ord(ARow.AllowBrowserSensitive)), FDb, 'bind allow_sensitive');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'step upsert session');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteChatSessionRepository.DeleteSession(const ASessionId: string);
var
  Err: PAnsiChar;
  Stmt: PSqlite3Stmt;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(FDb, 'BEGIN IMMEDIATE;', nil, nil, @Err), FDb, 'delete session begin');
  if Err <> nil then sqlite3_free(Err);
  try
    SqliteCheck(sqlite3_prepare_v2(FDb, 'DELETE FROM sessions WHERE id = ?1', -1, @Stmt, nil), FDb,
      'prepare delete session');
    try
      SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
        FDb, 'bind delete session id');
      SqliteStepDone(sqlite3_step(Stmt), FDb, 'step delete session');
    finally
      sqlite3_finalize(Stmt);
    end;
    Err := nil;
    SqliteCheck(sqlite3_exec(FDb, 'COMMIT;', nil, nil, @Err), FDb, 'delete session commit');
    if Err <> nil then sqlite3_free(Err);
  except
    ExecRollback;
    raise;
  end;
end;

procedure TSqliteChatSessionRepository.DeleteAllSessions;
var
  Err: PAnsiChar;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(FDb, 'DELETE FROM sessions;', nil, nil, @Err), FDb, 'delete all sessions');
  if Err <> nil then sqlite3_free(Err);
end;

procedure TSqliteChatSessionRepository.LoadMessages(const ASessionId: string; out AMessages: TChatMessageArray);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
  RoleS, ContentS, ToolId, Vis, Ts, TcJson, AttJson: string;
  Tokens: Integer;
begin
  SetLength(AMessages, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT role, content, tool_call_id, tokens_used, visual_summary, tool_calls_json, ' +
    'attachments_json, created_at FROM messages WHERE session_id = ?1 ORDER BY seq',
    -1, @Stmt, nil), FDb, 'prepare load messages');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
      FDb, 'bind load messages session');
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do
    begin
      SetLength(AMessages, N + 1);
      RoleS := ColumnText(Stmt, 0);
      ContentS := ColumnText(Stmt, 1);
      ToolId := ColumnText(Stmt, 2);
      Tokens := sqlite3_column_int(Stmt, 3);
      Vis := ColumnText(Stmt, 4);
      TcJson := ColumnText(Stmt, 5);
      AttJson := ColumnText(Stmt, 6);
      Ts := ColumnText(Stmt, 7);
      MessageFromDbColumns(RoleS, ContentS, ToolId, Vis, Ts, TcJson, AttJson, Tokens, AMessages[N]);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteChatSessionRepository.ReplaceMessages(const ASessionId: string;
  const AMessages: TChatMessageArray);
var
  Err: PAnsiChar;
  DelStmt, InsStmt: PSqlite3Stmt;
  I: Integer;
  RoleS, ContentS, ToolId, Vis, Ts, TcJson, AttJson: string;
  Tokens: Integer;
begin
  Err := nil;
  SqliteCheck(sqlite3_exec(FDb, 'BEGIN IMMEDIATE;', nil, nil, @Err), FDb, 'replace messages begin');
  if Err <> nil then sqlite3_free(Err);
  try
    SqliteCheck(sqlite3_prepare_v2(FDb, 'DELETE FROM messages WHERE session_id = ?1', -1, @DelStmt, nil), FDb,
      'prepare delete messages');
    try
      SqliteCheck(sqlite3_bind_text(DelStmt, 1, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
        FDb, 'bind delete messages session');
      SqliteStepDone(sqlite3_step(DelStmt), FDb, 'step delete messages');
    finally
      sqlite3_finalize(DelStmt);
    end;

    SqliteCheck(sqlite3_prepare_v2(FDb,
      'INSERT INTO messages(session_id, seq, role, content, tool_call_id, tokens_used, visual_summary, ' +
      'tool_calls_json, attachments_json, created_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)',
      -1, @InsStmt, nil), FDb, 'prepare insert message');
    try
      for I := 0 to High(AMessages) do
      begin
        RoleS := ChatRoleToString(AMessages[I].Role);
        ContentS := AMessages[I].Content;
        ToolId := AMessages[I].ToolCallId;
        Tokens := AMessages[I].TokensUsed;
        Vis := AMessages[I].VisualSummary;
        Ts := DateTimeToJsonIso(AMessages[I].Timestamp);
        ChatMessageToolAndAttachmentJson(AMessages[I], TcJson, AttJson);
        SqliteCheck(sqlite3_bind_text(InsStmt, 1, PAnsiChar(AnsiString(ASessionId)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg session');
        SqliteCheck(sqlite3_bind_int(InsStmt, 2, I + 1), FDb, 'bind msg seq');
        SqliteCheck(sqlite3_bind_text(InsStmt, 3, PAnsiChar(AnsiString(RoleS)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg role');
        SqliteCheck(sqlite3_bind_text(InsStmt, 4, PAnsiChar(AnsiString(ContentS)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg content');
        SqliteCheck(sqlite3_bind_text(InsStmt, 5, PAnsiChar(AnsiString(ToolId)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg tool_call_id');
        SqliteCheck(sqlite3_bind_int(InsStmt, 6, Tokens), FDb, 'bind msg tokens');
        SqliteCheck(sqlite3_bind_text(InsStmt, 6 + 1, PAnsiChar(AnsiString(Vis)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg visual');
        SqliteCheck(sqlite3_bind_text(InsStmt, 7 + 1, PAnsiChar(AnsiString(TcJson)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg tool_calls');
        SqliteCheck(sqlite3_bind_text(InsStmt, 8 + 1, PAnsiChar(AnsiString(AttJson)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg attachments');
        SqliteCheck(sqlite3_bind_text(InsStmt, 9 + 1, PAnsiChar(AnsiString(Ts)), -1, SQLITE_TRANSIENT),
          FDb, 'bind msg created');
        SqliteStepDone(sqlite3_step(InsStmt), FDb, 'step insert message');
        SqliteCheck(sqlite3_reset(InsStmt), FDb, 'reset insert message');
      end;
    finally
      sqlite3_finalize(InsStmt);
    end;

    Err := nil;
    SqliteCheck(sqlite3_exec(FDb, 'COMMIT;', nil, nil, @Err), FDb, 'replace messages commit');
    if Err <> nil then sqlite3_free(Err);
  except
    ExecRollback;
    raise;
  end;
end;

function TSqliteChatSessionRepository.GetPref(const AKey: string): string;
var
  Stmt: PSqlite3Stmt;
  RC: Integer;
begin
  Result := '';
  SqliteCheck(sqlite3_prepare_v2(FDb, 'SELECT value FROM session_prefs WHERE key = ?1', -1, @Stmt, nil), FDb,
    'prepare get pref');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AKey)), -1, SQLITE_TRANSIENT), FDb,
      'bind pref key');
    RC := sqlite3_step(Stmt);
    if RC = SQLITE_ROW then
      Result := ColumnText(Stmt, 0);
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteChatSessionRepository.SetPref(const AKey, AValue: string);
var
  Stmt: PSqlite3Stmt;
begin
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO session_prefs(key, value) VALUES(?1, ?2) ' +
    'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
    -1, @Stmt, nil), FDb, 'prepare set pref');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AKey)), -1, SQLITE_TRANSIENT), FDb,
      'bind set pref key');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(AValue)), -1, SQLITE_TRANSIENT), FDb,
      'bind set pref value');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'step set pref');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

end.