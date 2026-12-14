program test_chat_sessions;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uAgentTypes, uChatSessionStore,
  uChatMessageJson;

const
  WsId = 'chat-ws';

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-chatsess-' + IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function SessionJsonLegacyPath: string;
begin
  Result := TAppDatabase.ConfigRoot + 'sessions' + PathDelim + WsId + '.json';
end;

procedure TestRepositoryRoundTrip;
var
  Repo: IChatSessionRepository;
  RowA, RowB, Found: TChatSessionRow;
  Msgs: TChatMessageArray;
  NowS: string;
begin
  NowS := DateTimeToJsonIso(Now);
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  Repo := TAppDatabase.ChatSessions(WsId);

  RowA.Id := 'sess-a';
  RowA.Title := 'First';
  RowA.CreatedAt := NowS;
  RowA.ModifiedAt := NowS;
  RowA.Archived := False;
  RowA.ArchivedAt := '';
  RowA.AllowModifyOutside := False;
  RowA.AllowBrowserLocalhost := False;
  RowA.AllowBrowserInteractive := False;
  RowA.AllowBrowserSensitive := False;
  Repo.UpsertSession(RowA);

  RowB := RowA;
  RowB.Id := 'sess-b';
  RowB.Title := 'Second';
  Repo.UpsertSession(RowB);

  SetLength(Msgs, 2);
  Msgs[0].Role := crUser;
  Msgs[0].Content := 'hello user';
  Msgs[0].Timestamp := Now;
  Msgs[1].Role := crAssistant;
  Msgs[1].Content := 'hello assistant';
  Msgs[1].Timestamp := Now;
  Msgs[1].TokensUsed := 12;
  SetLength(Msgs[1].ToolCalls, 1);
  Msgs[1].ToolCalls[0].Id := 'tc1';
  Msgs[1].ToolCalls[0].Name := 'Shell';
  Msgs[1].ToolCalls[0].ArgumentsJson := '{"cmd":"echo"}';
  SetLength(Msgs[1].Attachments, 1);
  Msgs[1].Attachments[0].Kind := cakImage;
  Msgs[1].Attachments[0].RelativePath := 'img/demo.png';
  Msgs[1].Attachments[0].MimeType := 'image/png';
  Msgs[1].Attachments[0].OriginalName := 'demo.png';

  Repo.ReplaceMessages(RowA.Id, Msgs);
  TAppDatabase.CloseWorkspace(WsId);

  TAppDatabase.OpenWorkspace(WsId);
  Repo := TAppDatabase.ChatSessions(WsId);
  SetLength(Msgs, 0);
  Repo.LoadMessages(RowA.Id, Msgs);
  if Length(Msgs) <> 2 then
    Fail('Expected 2 messages after reopen');
  if Msgs[0].Role <> crUser then
    Fail('Message 1 role mismatch');
  if Msgs[0].Content <> 'hello user' then
    Fail('Message 1 content mismatch');
  if Msgs[1].Role <> crAssistant then
    Fail('Message 2 role mismatch');
  if Length(Msgs[1].ToolCalls) <> 1 then
    Fail('Expected one tool call');
  if Msgs[1].ToolCalls[0].Name <> 'Shell' then
    Fail('Tool call name mismatch');
  if Msgs[1].ToolCalls[0].ArgumentsJson <> '{"cmd":"echo"}' then
    Fail('Tool call arguments mismatch');
  if Length(Msgs[1].Attachments) <> 1 then
    Fail('Expected one attachment');
  if Msgs[1].Attachments[0].RelativePath <> 'img/demo.png' then
    Fail('Attachment path mismatch');
  if Msgs[1].TokensUsed <> 12 then
    Fail('Token count mismatch');

  Repo.SetPref('last_session_id', RowA.Id);
  TAppDatabase.CloseWorkspace(WsId);
  TAppDatabase.OpenWorkspace(WsId);
  Repo := TAppDatabase.ChatSessions(WsId);
  if Repo.GetPref('last_session_id') <> RowA.Id then
    Fail('last_session_id pref mismatch');

  if not Repo.FindSession(RowB.Id, Found) then
    Fail('Session B missing');
  Found.Archived := True;
  Found.ArchivedAt := DateTimeToJsonIso(Now);
  Repo.UpsertSession(Found);
  TAppDatabase.CloseWorkspace(WsId);

  TAppDatabase.OpenWorkspace(WsId);
  Repo := TAppDatabase.ChatSessions(WsId);
  if not Repo.FindSession(RowB.Id, Found) then
    Fail('Session B missing after archive reopen');
  if not Found.Archived then
    Fail('Archived flag not persisted');
  if Trim(Found.ArchivedAt) = '' then
    Fail('archived_at not persisted');
  TAppDatabase.CloseWorkspace(WsId);
end;

procedure TestStoreAllowModifyOutside;
var
  Store: TChatSessionStore;
  Info: TChatSessionInfo;
  Id: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Store := TChatSessionStore.Create;
  try
    Store.BindWorkspace(WsId);
    Id := Store.CreateSession('Perm');
    Store.SetAllowModifyOutside(Id, True);
  finally
    Store.Free;
  end;
  TAppDatabase.CloseWorkspace(WsId);

  Store := TChatSessionStore.Create;
  try
    Store.BindWorkspace(WsId);
    if not Store.FindSessionInfo(Id, Info) then
      Fail('Session not found for permission test');
    if not Info.AllowModifyOutside then
      Fail('allow_modify_outside not round-tripped');
  finally
    Store.Free;
  end;
  TAppDatabase.CloseWorkspace(WsId);
end;

procedure TestDeleteAndBadId;
var
  Repo: IChatSessionRepository;
  Rows: TChatSessionRows;
  Msgs: TChatMessageArray;
  Dummy: TChatSessionRow;
  BadDir: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  Repo := TAppDatabase.ChatSessions(WsId);
  if Repo.FindSession('sess-a', Dummy) then
    Repo.DeleteSession('sess-a');
  if not Repo.FindSession('sess-a', Dummy) then begin
    SetLength(Msgs, 0);
    Repo.LoadMessages('sess-a', Msgs);
    if Length(Msgs) <> 0 then
      Fail('Messages should be gone after delete');
  end;
  Repo.DeleteAllSessions;
  Repo.ListSessions(Rows);
  if Length(Rows) <> 0 then
    Fail('DeleteAllSessions should leave zero sessions');
  TAppDatabase.CloseWorkspace(WsId);

  try
    TAppDatabase.OpenWorkspace('bad/id');
    Fail('OpenWorkspace(bad/id) should raise');
  except
    on E: Exception do
      if Pos('Invalid workspace id', E.Message) = 0 then
        Fail('Unexpected exception: ' + E.Message);
  end;
  BadDir := TAppDatabase.ConfigRoot + 'workspaces' + PathDelim + 'bad' + PathDelim + 'id';
  if DirectoryExists(BadDir) then
    Fail('bad/id directory must not be created');
end;

procedure TestNoLegacyJsonFile;
var
  Store: TChatSessionStore;
begin
  if FileExists(SessionJsonLegacyPath) then
    Fail('Legacy JSON must not exist before test');
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Store := TChatSessionStore.Create;
  try
    Store.BindWorkspace(WsId);
    Store.CreateSession('SQLite only');
  finally
    Store.Free;
  end;
  if FileExists(SessionJsonLegacyPath) then
    Fail('Store must not create sessions/' + WsId + '.json');
  TAppDatabase.CloseWorkspace(WsId);
end;

begin
  TestRepositoryRoundTrip;
  TestStoreAllowModifyOutside;
  TestDeleteAndBadId;
  TestNoLegacyJsonFile;
  TAppDatabase.ClearConfigRootOverride;
  WriteLn('SQLite chat session tests passed.');
end.