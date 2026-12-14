unit uSqliteSyntaxSchemeRepository;

{$mode ObjFPC}{$H+}

interface

uses
  uRepositoryInterfaces, uSqlite3Embed;

type
  TSqliteSyntaxSchemeRepository = class(TInterfacedObject, ISyntaxSchemeRepository)
  private
    FDb: PSqlite3;
  public
    constructor Create(ADb: PSqlite3);
    procedure LoadAll(out ARows: TSyntaxSchemeRows);
    procedure Upsert(const ARow: TSyntaxSchemeRow);
    function DeleteCustom(const AId: string; out AError: string): Boolean;
  end;

implementation

uses
  SysUtils, uSqliteCheck;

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

constructor TSqliteSyntaxSchemeRepository.Create(ADb: PSqlite3);
begin
  inherited Create;
  if ADb = nil then
    raise Exception.Create('TSqliteSyntaxSchemeRepository requires an open database');
  FDb := ADb;
end;

procedure TSqliteSyntaxSchemeRepository.LoadAll(out ARows: TSyntaxSchemeRows);
var
  Stmt: PSqlite3Stmt;
  N: Integer;
begin
  SetLength(ARows, 0);
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'SELECT id, name, json_body, updated_at, built_in FROM syntax_schemes ' +
    'ORDER BY built_in DESC, name, id',
    -1, @Stmt, nil), FDb, 'prepare syntax_schemes load');
  try
    N := 0;
    while sqlite3_step(Stmt) = SQLITE_ROW do
    begin
      SetLength(ARows, N + 1);
      ARows[N].Id := ColumnText(Stmt, 0);
      ARows[N].Name := ColumnText(Stmt, 1);
      ARows[N].JsonBody := ColumnText(Stmt, 2);
      ARows[N].UpdatedAt := ColumnText(Stmt, 3);
      ARows[N].BuiltIn := sqlite3_column_int(Stmt, 4) <> 0;
      Inc(N);
    end;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

procedure TSqliteSyntaxSchemeRepository.Upsert(const ARow: TSyntaxSchemeRow);
var
  Stmt: PSqlite3Stmt;
begin
  SqliteCheck(sqlite3_prepare_v2(FDb,
    'INSERT INTO syntax_schemes(id, name, built_in, json_body, updated_at) VALUES(?1,?2,?3,?4,?5) ' +
    'ON CONFLICT(id) DO UPDATE SET name=excluded.name, built_in=excluded.built_in, ' +
    'json_body=excluded.json_body, updated_at=excluded.updated_at',
    -1, @Stmt, nil), FDb, 'prepare syntax_schemes upsert');
  try
    SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(ARow.Id)), -1, SQLITE_TRANSIENT), FDb, 'bind scheme id');
    SqliteCheck(sqlite3_bind_text(Stmt, 2, PAnsiChar(AnsiString(ARow.Name)), -1, SQLITE_TRANSIENT), FDb, 'bind scheme name');
    SqliteCheck(sqlite3_bind_int(Stmt, 3, Ord(ARow.BuiltIn)), FDb, 'bind scheme built_in');
    SqliteCheck(sqlite3_bind_text(Stmt, 4, PAnsiChar(AnsiString(ARow.JsonBody)), -1, SQLITE_TRANSIENT), FDb, 'bind scheme json');
    SqliteCheck(sqlite3_bind_text(Stmt, 5, PAnsiChar(AnsiString(ARow.UpdatedAt)), -1, SQLITE_TRANSIENT), FDb, 'bind scheme updated');
    SqliteStepDone(sqlite3_step(Stmt), FDb, 'step syntax_schemes upsert');
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSqliteSyntaxSchemeRepository.DeleteCustom(const AId: string; out AError: string): Boolean;
var
  Found: TSyntaxSchemeRow;
  Rows: TSyntaxSchemeRows;
  I: Integer;
  Stmt: PSqlite3Stmt;
begin
  AError := '';
  Result := False;
  LoadAll(Rows);
  for I := 0 to High(Rows) do
    if SameText(Rows[I].Id, AId) then
    begin
      Found := Rows[I];
      if Found.BuiltIn then
      begin
        AError := 'Built-in schemes cannot be removed.';
        Exit;
      end;
      SqliteCheck(sqlite3_prepare_v2(FDb, 'DELETE FROM syntax_schemes WHERE id = ?1', -1, @Stmt, nil), FDb,
        'prepare delete scheme');
      try
        SqliteCheck(sqlite3_bind_text(Stmt, 1, PAnsiChar(AnsiString(AId)), -1, SQLITE_TRANSIENT), FDb,
          'bind delete scheme id');
        SqliteStepDone(sqlite3_step(Stmt), FDb, 'step delete scheme');
      finally
        sqlite3_finalize(Stmt);
      end;
      Exit(True);
    end;
  AError := 'Scheme not found.';
end;

end.