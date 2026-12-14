unit uChatSessionStore;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, uAgentTypes, uRepositoryInterfaces;

type
  TChatSessionInfo = record
    Id: string;
    Title: string;
    Created: TDateTime;
    Modified: TDateTime;
    Archived: Boolean;
    ArchivedAt: TDateTime;
    AllowModifyOutside: Boolean;
    AllowBrowserLocalhost: Boolean;
    AllowBrowserInteractive: Boolean;
    AllowBrowserSensitive: Boolean;
  end;

  TChatSessionStore = class
  private
    FWorkspaceId: string;
    FSessions: array of TChatSessionInfo;
    FLastSessionId: string;
    FFileLock: TCriticalSection;
    FRepo: IChatSessionRepository;
    function IndexOfSession(const ASessionId: string): Integer;
    procedure EnsureLoaded;
    procedure ReloadFromRepo;
    function SessionRowFromInfo(const AInfo: TChatSessionInfo): TChatSessionRow;
    procedure InfoFromSessionRow(const ARow: TChatSessionRow; out AInfo: TChatSessionInfo);
    procedure PersistSession(const AInfo: TChatSessionInfo);
  public
    constructor Create;
    destructor Destroy; override;
    procedure BindWorkspace(const AWorkspaceId: string);
    function SessionCount: Integer;
    function GetSessionInfo(AIndex: Integer): TChatSessionInfo;
    function GetLastSessionId: string;
    procedure SetLastSessionId(const ASessionId: string);

    function CreateSession(const ATitle: string): string;
    function LoadSessionMessages(const ASessionId: string; out AMessages: TChatMessageArray): Boolean;
    procedure SaveSessionMessages(const ASessionId: string; const AMessages: TChatMessageArray);
    procedure DeleteSession(const ASessionId: string);
    procedure DeleteAllForWorkspace(const AWorkspaceId: string);
    function FindSessionInfo(const ASessionId: string; out AInfo: TChatSessionInfo): Boolean;
    procedure SetSessionArchived(const ASessionId: string; AArchived: Boolean);
    procedure SetAllowModifyOutside(const ASessionId: string; AValue: Boolean);
    procedure SetAllowBrowserLocalhost(const ASessionId: string; AValue: Boolean);
    procedure SetAllowBrowserInteractive(const ASessionId: string; AValue: Boolean);
    procedure SetAllowBrowserSensitive(const ASessionId: string; AValue: Boolean);
    procedure UpdateSessionTitle(const ASessionId, ATitle: string);
  end;

function NewSessionId: string;

implementation

uses
  uAppDatabase, uChatMessageJson, DateUtils;

function SessionIdTick: QWord;
begin
  Result := QWord(Trunc(Now * MSecsPerDay)) xor QWord(GetProcessID);
end;

function NewSessionId: string;
begin
  Result := 'sess_' + IntToHex(SessionIdTick, 16) + '_' + IntToHex(Random($7FFFFFFF), 8);
end;

procedure TChatSessionStore.InfoFromSessionRow(const ARow: TChatSessionRow; out AInfo: TChatSessionInfo);
begin
  AInfo.Id := ARow.Id;
  AInfo.Title := ARow.Title;
  AInfo.Created := SafeJsonIsoToDateTime(ARow.CreatedAt);
  AInfo.Modified := SafeJsonIsoToDateTime(ARow.ModifiedAt);
  AInfo.Archived := ARow.Archived;
  if Trim(ARow.ArchivedAt) <> '' then
    AInfo.ArchivedAt := SafeJsonIsoToDateTime(ARow.ArchivedAt)
  else
    AInfo.ArchivedAt := 0;
  AInfo.AllowModifyOutside := ARow.AllowModifyOutside;
  AInfo.AllowBrowserLocalhost := ARow.AllowBrowserLocalhost;
  AInfo.AllowBrowserInteractive := ARow.AllowBrowserInteractive;
  AInfo.AllowBrowserSensitive := ARow.AllowBrowserSensitive;
end;

function TChatSessionStore.SessionRowFromInfo(const AInfo: TChatSessionInfo): TChatSessionRow;
begin
  Result.Id := AInfo.Id;
  Result.Title := AInfo.Title;
  Result.CreatedAt := DateTimeToJsonIso(AInfo.Created);
  Result.ModifiedAt := DateTimeToJsonIso(AInfo.Modified);
  Result.Archived := AInfo.Archived;
  if AInfo.Archived and (AInfo.ArchivedAt <> 0) then
    Result.ArchivedAt := DateTimeToJsonIso(AInfo.ArchivedAt)
  else
    Result.ArchivedAt := '';
  Result.AllowModifyOutside := AInfo.AllowModifyOutside;
  Result.AllowBrowserLocalhost := AInfo.AllowBrowserLocalhost;
  Result.AllowBrowserInteractive := AInfo.AllowBrowserInteractive;
  Result.AllowBrowserSensitive := AInfo.AllowBrowserSensitive;
end;

procedure TChatSessionStore.PersistSession(const AInfo: TChatSessionInfo);
begin
  if FRepo = nil then
    Exit;
  FRepo.UpsertSession(SessionRowFromInfo(AInfo));
end;

{ TChatSessionStore }

constructor TChatSessionStore.Create;
begin
  inherited Create;
  FFileLock := TCriticalSection.Create;
end;

destructor TChatSessionStore.Destroy;
begin
  FFileLock.Free;
  inherited Destroy;
end;

function TChatSessionStore.IndexOfSession(const ASessionId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FSessions) do
    if SameText(FSessions[I].Id, ASessionId) then
      Exit(I);
  Result := -1;
end;

procedure TChatSessionStore.ReloadFromRepo;
var
  Rows: TChatSessionRows;
  I: Integer;
begin
  SetLength(FSessions, 0);
  FLastSessionId := '';
  if (FRepo = nil) or (FWorkspaceId = '') then
    Exit;
  FRepo.ListSessions(Rows);
  SetLength(FSessions, Length(Rows));
  for I := 0 to High(Rows) do
    InfoFromSessionRow(Rows[I], FSessions[I]);
  FLastSessionId := FRepo.GetPref('last_session_id');
end;

procedure TChatSessionStore.EnsureLoaded;
begin
  if FWorkspaceId = '' then begin
    FRepo := nil;
    SetLength(FSessions, 0);
    FLastSessionId := '';
    Exit;
  end;
  TAppDatabase.OpenWorkspace(FWorkspaceId);
  FRepo := TAppDatabase.ChatSessions(FWorkspaceId);
  ReloadFromRepo;
end;

procedure TChatSessionStore.BindWorkspace(const AWorkspaceId: string);
begin
  if FWorkspaceId <> AWorkspaceId then begin
    FWorkspaceId := AWorkspaceId;
    FRepo := nil;
    SetLength(FSessions, 0);
    FLastSessionId := '';
    FFileLock.Enter;
    try
      if FWorkspaceId <> '' then
        EnsureLoaded;
    finally
      FFileLock.Leave;
    end;
  end;
end;

function TChatSessionStore.SessionCount: Integer;
begin
  Result := Length(FSessions);
end;

function TChatSessionStore.GetSessionInfo(AIndex: Integer): TChatSessionInfo;
begin
  Result := FSessions[AIndex];
end;

function TChatSessionStore.GetLastSessionId: string;
begin
  Result := FLastSessionId;
end;

procedure TChatSessionStore.SetLastSessionId(const ASessionId: string);
begin
  FFileLock.Enter;
  try
    FLastSessionId := ASessionId;
    if FRepo <> nil then
      FRepo.SetPref('last_session_id', ASessionId);
  finally
    FFileLock.Leave;
  end;
end;

function TChatSessionStore.CreateSession(const ATitle: string): string;
var
  Info: TChatSessionInfo;
  Empty: TChatMessageArray;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Info.Id := NewSessionId;
    if Trim(ATitle) <> '' then
      Info.Title := Trim(ATitle)
    else
      Info.Title := 'Chat ' + IntToStr(Length(FSessions) + 1);
    Info.Created := Now;
    Info.Modified := Info.Created;
    Info.Archived := False;
    Info.ArchivedAt := 0;
    Info.AllowModifyOutside := False;
    Info.AllowBrowserLocalhost := False;
    Info.AllowBrowserInteractive := False;
    Info.AllowBrowserSensitive := False;

    PersistSession(Info);
    SetLength(Empty, 0);
    FRepo.ReplaceMessages(Info.Id, Empty);

    SetLength(FSessions, Length(FSessions) + 1);
    FSessions[High(FSessions)] := Info;
    SetLastSessionId(Info.Id);
    Result := Info.Id;
  finally
    FFileLock.Leave;
  end;
end;

function TChatSessionStore.LoadSessionMessages(const ASessionId: string;
  out AMessages: TChatMessageArray): Boolean;
var
  Dummy: TChatSessionRow;
begin
  Result := False;
  SetLength(AMessages, 0);
  FFileLock.Enter;
  try
    EnsureLoaded;
    if FRepo = nil then
      Exit;
    if not FRepo.FindSession(ASessionId, Dummy) then
      Exit;
    FRepo.LoadMessages(ASessionId, AMessages);
    Result := True;
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.SaveSessionMessages(const ASessionId: string;
  const AMessages: TChatMessageArray);
var
  Idx: Integer;
begin
  if FWorkspaceId = '' then
    Exit;
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;

    FSessions[Idx].Modified := Now;
    FRepo.ReplaceMessages(ASessionId, AMessages);
    PersistSession(FSessions[Idx]);
    SetLastSessionId(ASessionId);
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.DeleteSession(const ASessionId: string);
var
  Idx, I: Integer;
  Rows: TChatSessionRows;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;

    FRepo.DeleteSession(ASessionId);

    for I := Idx to High(FSessions) - 1 do
      FSessions[I] := FSessions[I + 1];
    SetLength(FSessions, Length(FSessions) - 1);

    if SameText(FLastSessionId, ASessionId) then begin
      FRepo.ListSessions(Rows);
      if Length(Rows) > 0 then
        SetLastSessionId(Rows[0].Id)
      else
        SetLastSessionId('');
    end;
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.DeleteAllForWorkspace(const AWorkspaceId: string);
begin
  FFileLock.Enter;
  try
    if FWorkspaceId = AWorkspaceId then begin
      EnsureLoaded;
      if FRepo <> nil then begin
        FRepo.DeleteAllSessions;
        FRepo.SetPref('last_session_id', '');
      end;
      SetLength(FSessions, 0);
      FLastSessionId := '';
    end;
  finally
    FFileLock.Leave;
  end;
end;

function TChatSessionStore.FindSessionInfo(const ASessionId: string; out AInfo: TChatSessionInfo): Boolean;
var
  Idx: Integer;
begin
  EnsureLoaded;
  Idx := IndexOfSession(ASessionId);
  if Idx < 0 then
    Exit(False);
  AInfo := FSessions[Idx];
  Result := True;
end;

procedure TChatSessionStore.SetSessionArchived(const ASessionId: string; AArchived: Boolean);
var
  Idx: Integer;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;

    FSessions[Idx].Archived := AArchived;
    if AArchived then
      FSessions[Idx].ArchivedAt := Now
    else
      FSessions[Idx].ArchivedAt := 0;
    PersistSession(FSessions[Idx]);
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.SetAllowModifyOutside(const ASessionId: string; AValue: Boolean);
var
  Idx: Integer;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;
    FSessions[Idx].AllowModifyOutside := AValue;
    PersistSession(FSessions[Idx]);
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.SetAllowBrowserLocalhost(const ASessionId: string; AValue: Boolean);
var
  Idx: Integer;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;
    FSessions[Idx].AllowBrowserLocalhost := AValue;
    PersistSession(FSessions[Idx]);
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.SetAllowBrowserInteractive(const ASessionId: string; AValue: Boolean);
var
  Idx: Integer;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;
    FSessions[Idx].AllowBrowserInteractive := AValue;
    PersistSession(FSessions[Idx]);
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.SetAllowBrowserSensitive(const ASessionId: string; AValue: Boolean);
var
  Idx: Integer;
begin
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;
    FSessions[Idx].AllowBrowserSensitive := AValue;
    PersistSession(FSessions[Idx]);
  finally
    FFileLock.Leave;
  end;
end;

procedure TChatSessionStore.UpdateSessionTitle(const ASessionId, ATitle: string);
var
  Idx: Integer;
  T: string;
begin
  T := Trim(ATitle);
  if T = '' then
    Exit;
  FFileLock.Enter;
  try
    EnsureLoaded;
    Idx := IndexOfSession(ASessionId);
    if Idx < 0 then
      Exit;

    FSessions[Idx].Title := T;
    FSessions[Idx].Modified := Now;
    PersistSession(FSessions[Idx]);
  finally
    FFileLock.Leave;
  end;
end;

end.