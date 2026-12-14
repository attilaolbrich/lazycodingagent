unit uSqliteAgentRoleRepository;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteAgentRoleRepository = class(TInterfacedObject, IAgentRoleRepository)
  private
    FDb: PSqlite3;
    function IsoTimestampNow: string;
    function ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
    function RowFromStmt(AStmt: PSqlite3Stmt): TAgentRoleRow;
  public
    constructor Create(ADb: PSqlite3);
    procedure Upsert(const ARole: TAgentRoleRow);
    function Find(const AId: string; out ARole: TAgentRoleRow): Boolean;
    procedure ListRoles(out ARoles: TAgentRoleRows);
    function ToolAllowed(const ARoleId, AToolName: string): Boolean;
  end;

implementation

uses
  uSqliteCheck, uAgentRoles;

constructor TSqliteAgentRoleRepository.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteAgentRoleRepository requires an open database');
  FDb := ADb;
end;

function TSqliteAgentRoleRepository.IsoTimestampNow: string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', Now);
end;

function TSqliteAgentRoleRepository.ColumnText(AStmt: PSqlite3Stmt; ACol: Integer): string;
var
  P: PAnsiChar;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P <> nil then
    Result := string(P)
  else
    Result := '';
end;

function TSqliteAgentRoleRepository.RowFromStmt(AStmt: PSqlite3Stmt): TAgentRoleRow;
begin
  Result.Id := ColumnText(AStmt, 0);
  Result.Name := ColumnText(AStmt, 1);
  Result.Instructions := ColumnText(AStmt, 2);
  Result.ModelId := ColumnText(AStmt, 3);
  Result.ToolsJson := ColumnText(AStmt, 4);
  Result.AllowWrite := sqlite3_column_int(AStmt, 5) <> 0;
  Result.MaxSteps := sqlite3_column_int(AStmt, 6);
  Result.MaxRetries := sqlite3_column_int(AStmt, 7);
end;

procedure TSqliteAgentRoleRepository.Upsert(const ARole: TAgentRoleRow);
var
  Stmt: PSqlite3Stmt;
  AllowWrite: Integer;
  UpdatedAt: string;
begin
  AllowWrite := 0;
  if ARole.AllowWrite then
    AllowWrite := 1;
  UpdatedAt := IsoTimestampNow;
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO agent_roles(id, name, instructions, model_id, tools_json, allow_write, ' +
    'max_steps, max_retries, updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9) ' +
    'ON CONFLICT(id) DO UPDATE SET name=excluded.name, instructions=excluded.instructions, ' +
    'model_id=excluded.model_id, tools_json=excluded.tools_json, ' +
    'allow_write=excluded.allow_write, max_steps=excluded.max_steps, ' +
    'max_retries=excluded.max_retries, updated_at=excluded.updated_at',
    -1, @Stmt, nil), FDb, 'upsert agent role');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ARole.Id)), -1,
      SQLITE_TRANSIENT), FDb, 'bind id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ARole.Name)), -1,
      SQLITE_TRANSIENT), FDb, 'bind name');
    SqliteCheck(sqlite3_bind_text(Stmt, 3, PAnsiChar(AnsiString(ARole.Instructions)), -1,
      SQLITE_TRANSIENT), FDb, 'bind instructions');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(ARole.ModelId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind model');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(ARole.ToolsJson)), -1,
      SQLITE_TRANSIENT), FDb, 'bind tools');
    SqliteCheck(sqlite3_bind_int(Stmt, 6, AllowWrite), FDb, 'bind allow_write');
    SqliteCheck(sqlite3_bind_int(Stmt, 7, ARole.MaxSteps), FDb, 'bind max_steps');
    SqliteCheck(sqlite3_bind_int(Stmt, 8, ARole.MaxRetries), FDb, 'bind max_retries');
    SqliteCheck(sqlite3_bind_text(Stmt, 9, PAnsiChar(AnsiString(UpdatedAt)), -1,
      SQLITE_TRANSIENT), FDb, 'bind updated_at');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'upsert agent role');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteAgentRoleRepository.Find(const AId: string; out ARole: TAgentRoleRow): Boolean;
var
  Stmt: PSqlite3Stmt;
begin
  Result := False;
  FillChar(ARole, SizeOf(ARole), 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, name, instructions, model_id, tools_json, allow_write, max_steps, max_retries ' +
    'FROM agent_roles WHERE id=?1',
    -1, @Stmt, nil), FDb, 'find agent role');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1,
      SQLITE_TRANSIENT), FDb, 'bind id');
    if sqlite3_step(Stmt) <> SQLITE_ROW then
      Exit;
    ARole := RowFromStmt(Stmt);
    Result := True;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteAgentRoleRepository.ListRoles(out ARoles: TAgentRoleRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(ARoles, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, name, instructions, model_id, tools_json, allow_write, max_steps, max_retries ' +
    'FROM agent_roles ORDER BY id',
    -1, @Stmt, nil), FDb, 'list agent roles');
  try
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do begin
      SetLength(ARoles, N + 1);
      ARoles[N] := RowFromStmt(Stmt);
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteAgentRoleRepository.ToolAllowed(const ARoleId, AToolName: string): Boolean;
var
  Row: TAgentRoleRow;
begin
  if not Find(ARoleId, Row) then
    Exit(False);
  Result := RoleAllowsTool(Row, AToolName);
end;

end.