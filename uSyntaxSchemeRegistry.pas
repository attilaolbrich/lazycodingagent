unit uSyntaxSchemeRegistry;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uSyntaxScheme, uRepositoryInterfaces;

type
  TSyntaxSchemeEntry = record
    Id: string;
    Name: string;
    FileName: string;
    JsonBody: string;
    BuiltIn: Boolean;
  end;

  TSyntaxSchemeRegistry = class
  private
    FEntries: array of TSyntaxSchemeEntry;
    FActiveId: string;
    FActiveScheme: TSyntaxScheme;
    function IndexOfId(const AId: string): Integer;
    procedure ReloadActiveScheme;
    function RowFromEntry(const AEntry: TSyntaxSchemeEntry): TSyntaxSchemeRow;
    function NowIso: string;
  public
    constructor Create;
    function Count: Integer;
    function GetEntry(AIndex: Integer): TSyntaxSchemeEntry;
    function FindById(const AId: string; out AEntry: TSyntaxSchemeEntry): Boolean;
    property ActiveId: string read FActiveId;
    property ActiveScheme: TSyntaxScheme read FActiveScheme;
    procedure Load;
    procedure Save;
    procedure SetActive(const AId: string);
    function ImportFromFile(const ASourcePath: string; out AError: string): string;
    function Remove(const AId: string; out AError: string): Boolean;
    procedure EnsureLoaded;
  end;

const
  SYNTAX_ACTIVE_SETTING_KEY = 'syntax.active_id';
  SYNTAX_BUILTIN_SCHEME_ID = 'builtin-generic';

implementation

uses
  uAppDatabase, uChatMessageJson;

function TSyntaxSchemeRegistry.NowIso: string;
begin
  Result := DateTimeToJsonIso(Now);
end;

function TSyntaxSchemeRegistry.RowFromEntry(const AEntry: TSyntaxSchemeEntry): TSyntaxSchemeRow;
begin
  Result.Id := AEntry.Id;
  Result.Name := AEntry.Name;
  Result.JsonBody := AEntry.JsonBody;
  Result.UpdatedAt := NowIso;
  Result.BuiltIn := AEntry.BuiltIn;
end;

constructor TSyntaxSchemeRegistry.Create;
begin
  inherited Create;
  FActiveScheme := DefaultGenericClikeScheme;
  FActiveId := SYNTAX_BUILTIN_SCHEME_ID;
end;

function TSyntaxSchemeRegistry.IndexOfId(const AId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to Count - 1 do
    if SameText(FEntries[I].Id, AId) then
      Exit(I);
  Result := -1;
end;

procedure TSyntaxSchemeRegistry.ReloadActiveScheme;
var
  Entry: TSyntaxSchemeEntry;
  Err: string;
begin
  if not FindById(FActiveId, Entry) then begin
    FActiveScheme := DefaultGenericClikeScheme;
    FActiveScheme.Id := FActiveId;
    Exit;
  end;
  if not LoadSchemeFromJsonText(Entry.JsonBody, Entry.Id, Entry.FileName, FActiveScheme, Err) then
    FActiveScheme := DefaultGenericClikeScheme
  else
    FActiveScheme.Id := Entry.Id;
end;

procedure TSyntaxSchemeRegistry.EnsureLoaded;
begin
  if Count = 0 then
    Load;
end;

procedure TSyntaxSchemeRegistry.Load;
var
  Rows: TSyntaxSchemeRows;
  Repo: ISyntaxSchemeRepository;
  ActiveCandidate: string;
  I: Integer;
  E: TSyntaxSchemeEntry;
begin
  if not TAppDatabase.IsGlobalOpen then
    TAppDatabase.OpenGlobal;
  Repo := TAppDatabase.GlobalSyntaxSchemes;
  Repo.LoadAll(Rows);
  SetLength(FEntries, Length(Rows));
  for I := 0 to High(Rows) do begin
    E.Id := Rows[I].Id;
    E.Name := Rows[I].Name;
    E.JsonBody := Rows[I].JsonBody;
    E.FileName := Rows[I].Id + '.json';
    E.BuiltIn := Rows[I].BuiltIn;
    FEntries[I] := E;
  end;
  FActiveId := SYNTAX_BUILTIN_SCHEME_ID;
  if TAppDatabase.GlobalSettings.TryGet(SYNTAX_ACTIVE_SETTING_KEY, ActiveCandidate) then
    if IndexOfId(ActiveCandidate) >= 0 then
      FActiveId := ActiveCandidate;
  if IndexOfId(FActiveId) < 0 then begin
    if Count > 0 then
      FActiveId := FEntries[0].Id
    else
      FActiveId := SYNTAX_BUILTIN_SCHEME_ID;
  end;
  ReloadActiveScheme;
end;

procedure TSyntaxSchemeRegistry.Save;
var
  Repo: ISyntaxSchemeRepository;
  I: Integer;
begin
  if not TAppDatabase.IsGlobalOpen then
    TAppDatabase.OpenGlobal;
  Repo := TAppDatabase.GlobalSyntaxSchemes;
  for I := 0 to Count - 1 do
    Repo.Upsert(RowFromEntry(FEntries[I]));
end;

procedure TSyntaxSchemeRegistry.SetActive(const AId: string);
begin
  if IndexOfId(AId) < 0 then
    Exit;
  FActiveId := AId;
  ReloadActiveScheme;
  if TAppDatabase.IsGlobalOpen then
    TAppDatabase.GlobalSettings.SetString(SYNTAX_ACTIVE_SETTING_KEY, AId);
end;

function TSyntaxSchemeRegistry.ImportFromFile(const ASourcePath: string; out AError: string): string;
var
  Scheme: TSyntaxScheme;
  BaseName, NewId, JsonText: string;
  SL: TStringList;
  E: TSyntaxSchemeEntry;
  N: Integer;
  Repo: ISyntaxSchemeRepository;
  Row: TSyntaxSchemeRow;
  SR: TSearchRec;
begin
  AError := '';
  Result := '';
  if FindFirst(ASourcePath, faAnyFile, SR) <> 0 then begin
    AError := 'File not found.';
    Exit('');
  end;
  try
    if SR.Size > 1048576 then begin
      AError := 'Scheme file is larger than 1 MiB.';
      Exit('');
    end;
  finally
    FindClose(SR);
  end;
  if not LoadSchemeFromJsonFile(ASourcePath, Scheme, AError) then
    Exit('');
  EnsureLoaded;
  BaseName := ChangeFileExt(ExtractFileName(ASourcePath), '');
  NewId := LowerCase(StringReplace(BaseName, ' ', '-', [rfReplaceAll]));
  if NewId = '' then
    NewId := 'imported-scheme';
  if IndexOfId(NewId) >= 0 then begin
    N := 2;
    while IndexOfId(NewId + '-' + IntToStr(N)) >= 0 do
      Inc(N);
    NewId := NewId + '-' + IntToStr(N);
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(ASourcePath);
    JsonText := SL.Text;
  finally
    SL.Free;
  end;
  E.Id := NewId;
  E.Name := Scheme.Name;
  if E.Name = '' then
    E.Name := BaseName;
  E.FileName := NewId + '.json';
  E.JsonBody := JsonText;
  E.BuiltIn := False;
  SetLength(FEntries, Length(FEntries) + 1);
  FEntries[High(FEntries)] := E;
  if not TAppDatabase.IsGlobalOpen then
    TAppDatabase.OpenGlobal;
  Repo := TAppDatabase.GlobalSyntaxSchemes;
  Row := RowFromEntry(E);
  Repo.Upsert(Row);
  Result := NewId;
end;

function TSyntaxSchemeRegistry.Remove(const AId: string; out AError: string): Boolean;
var
  Idx, I: Integer;
  Repo: ISyntaxSchemeRepository;
begin
  AError := '';
  Idx := IndexOfId(AId);
  if Idx < 0 then begin
    AError := 'Scheme not found.';
    Exit(False);
  end;
  EnsureLoaded;
  if not TAppDatabase.IsGlobalOpen then
    TAppDatabase.OpenGlobal;
  Repo := TAppDatabase.GlobalSyntaxSchemes;
  if not Repo.DeleteCustom(AId, AError) then
    Exit(False);
  for I := Idx to Count - 2 do
    FEntries[I] := FEntries[I + 1];
  SetLength(FEntries, Count - 1);
  if SameText(FActiveId, AId) then begin
    if Count > 0 then
      SetActive(FEntries[0].Id)
    else
      SetActive(SYNTAX_BUILTIN_SCHEME_ID);
  end;
  Result := True;
end;

function TSyntaxSchemeRegistry.Count: Integer;
begin
  Result := Length(FEntries);
end;

function TSyntaxSchemeRegistry.GetEntry(AIndex: Integer): TSyntaxSchemeEntry;
begin
  Result := FEntries[AIndex];
end;

function TSyntaxSchemeRegistry.FindById(const AId: string; out AEntry: TSyntaxSchemeEntry): Boolean;
var
  Idx: Integer;
begin
  Idx := IndexOfId(AId);
  if Idx < 0 then
    Exit(False);
  AEntry := FEntries[Idx];
  Result := True;
end;

end.