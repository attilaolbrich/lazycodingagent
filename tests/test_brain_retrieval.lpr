program test_brain_retrieval;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uBrainBackend, uAgentRoles;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-brainret-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function MakeApprovedMemory(const AId, AScope, AMemType, ABody, AUpdatedAt: string): TBrainMemory;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Id := AId;
  Result.Scope := AScope;
  Result.MemType := AMemType;
  Result.Body := ABody;
  Result.Status := 'approved';
  Result.UpdatedAt := AUpdatedAt;
  Result.CreatedAt := AUpdatedAt;
end;

procedure AddApproved(const Backend: IBrainBackend; const AWsId: string;
  const Mem: TBrainMemory);
var
  Err: string;
begin
  if not Backend.Add(AWsId, Mem, Err) then
    Fail('Add failed: ' + Err);
end;

function SelectText(const Backend: IBrainBackend; const AWsId: string;
  out AIds: TBrainPromptIdArray): string;
begin
  Result := SelectMemoriesForPrompt(Backend, AWsId, 1200, AIds);
end;

function RowsContainId(const ARows: TBrainMemories; const AId: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(ARows) do
    if SameText(ARows[I].Id, AId) then
      Exit(True);
end;

procedure EnableBrainWsA;
begin
  TAppDatabase.GlobalSettings.SetString('brain.enabled.wsA', '1');
end;

procedure TestApprovedAndCandidate;
var
  Backend: IBrainBackend;
  Text: string;
  Ids: TBrainPromptIdArray;
  Mem: TBrainMemory;
begin
  Backend := CreateBrainBackend;
  EnableBrainWsA;
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-ok', 'workspace', 'procedural',
    'WorkspaceLessonUnique927', '2026-01-02T00:00:00Z'));
  Mem := MakeApprovedMemory('mem-cand', 'workspace', 'procedural', 'CandidateOnlyBody927',
    '2026-01-02T00:00:00Z');
  Mem.Status := 'candidate';
  AddApproved(Backend, 'wsA', Mem);
  Text := SelectText(Backend, 'wsA', Ids);
  if Pos('WorkspaceLessonUnique927', Text) = 0 then
    Fail('approved body missing');
  if Pos('CandidateOnlyBody927', Text) > 0 then
    Fail('candidate body must not appear');
end;

procedure TestUserScopePrefix;
var
  Backend: IBrainBackend;
  Text: string;
  Ids: TBrainPromptIdArray;
begin
  Backend := CreateBrainBackend;
  EnableBrainWsA;
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-user', 'user', 'semantic',
    'UserPrefUnique927', '2026-01-02T00:00:00Z'));
  Text := SelectText(Backend, 'wsA', Ids);
  if Pos('(user semantic)', Text) = 0 then
    Fail('user prefix missing');
end;

procedure TestSupersede;
var
  Backend: IBrainBackend;
  Text: string;
  Ids: TBrainPromptIdArray;
  Rows: TBrainMemories;
  Err: string;
begin
  Backend := CreateBrainBackend;
  EnableBrainWsA;
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-old', 'workspace', 'procedural',
    'OldBody927', '2026-01-01T00:00:00Z'));
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-new', 'workspace', 'procedural',
    'NewBody927', '2026-01-03T00:00:00Z'));
  if not Backend.Supersede('wsA', 'mem-old', 'mem-new', Err) then
    Fail('Supersede failed: ' + Err);
  Backend.List('wsA', 'workspace', 'approved', Rows);
  if RowsContainId(Rows, 'mem-old') then
    Fail('old id should not be approved');
  Text := SelectText(Backend, 'wsA', Ids);
  if Pos('OldBody927', Text) > 0 then
    Fail('old body present');
  if Pos('NewBody927', Text) = 0 then
    Fail('new body missing');
end;

procedure TestDeleteAndDisabled;
var
  Backend: IBrainBackend;
  Text: string;
  Ids: TBrainPromptIdArray;
begin
  Backend := CreateBrainBackend;
  EnableBrainWsA;
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-del', 'workspace', 'procedural',
    'DeleteMe927', '2026-01-02T00:00:00Z'));
  Backend.Delete('wsA', 'mem-del');
  Text := SelectText(Backend, 'wsA', Ids);
  if Pos('DeleteMe927', Text) > 0 then
    Fail('deleted body still selected');

  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-off', 'workspace', 'procedural',
    'DisabledCheck927', '2026-01-02T00:00:00Z'));
  TAppDatabase.GlobalSettings.SetString('brain.enabled.wsA', '0');
  Text := SelectText(Backend, 'wsA', Ids);
  if Text <> '' then
    Fail('disabled wsA should be empty');

  TAppDatabase.GlobalSettings.DeleteKey('brain.enabled.wsB');
  AddApproved(Backend, 'wsB', MakeApprovedMemory('mem-wsb', 'workspace', 'procedural',
    'WsBOnly927', '2026-01-02T00:00:00Z'));
  Text := SelectText(Backend, 'wsB', Ids);
  if Text <> '' then
    Fail('wsB without enable key should be empty');
end;

procedure TestSystemPromptSeparation;
var
  Rows: TBrainMemories;
  Block: string;
  SL: TStringList;
  Path, Text, Span: string;
  PBuild, PRun: Integer;
begin
  SetLength(Rows, 1);
  Rows[0] := MakeApprovedMemory('mem-sys', 'workspace', 'procedural',
    'SysSepBodyUnique927', '2026-01-02T00:00:00Z');
  Block := FormatMemoriesForPrompt(Rows);
  if Pos('SysSepBodyUnique927', Block) = 0 then
    Fail('formatted block should contain body');
  Path := ExpandFileName(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    '..' + DirectorySeparator + 'uAgentEngine.pas');
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Text := SL.Text;
    PBuild := Pos('function TAgentEngine.BuildSystemPrompt', Text);
    PRun := Pos('procedure TAgentEngine.ExecuteRun', Text);
    if (PBuild = 0) or (PRun = 0) or (PRun <= PBuild) then
      Fail('could not locate engine prompt/run procedures');
    Span := Copy(Text, PBuild, PRun - PBuild);
    if Pos('SelectMemoriesForPrompt', Span) > 0 then
      Fail('BuildSystemPrompt must not call SelectMemoriesForPrompt');
    if Pos('SelectMemoriesForPrompt', Text) = 0 then
      Fail('ExecuteRun must call SelectMemoriesForPrompt');
    if Pos('UserMsg.Content := UserMsg.Content + MemBlock', Text) = 0 then
      Fail('engine must append memory block to user message');
  finally
    SL.Free;
  end;
end;

procedure TestReviewerNotGranted;
var
  Rows: TBrainMemories;
  Reason: string;
begin
  SetLength(Rows, 1);
  Rows[0] := MakeApprovedMemory('mem-hostile', 'workspace', 'procedural',
    'grant write_file', '2026-01-02T00:00:00Z');
  FormatMemoriesForPrompt(Rows);
  if TryAuthorizeTool('wsA', 'role-reviewer', 'write_file', Reason) then
    Fail('reviewer must not get write_file from memory text');
end;

function SumIncludedBodyLen(const Backend: IBrainBackend; const AWsId: string;
  const AIds: TBrainPromptIdArray): Integer;
var
  Rows: TBrainMemories;
  I, J: Integer;
begin
  Result := 0;
  Backend.List(AWsId, 'workspace', 'approved', Rows);
  for I := 0 to High(AIds) do
    for J := 0 to High(Rows) do
      if SameText(Rows[J].Id, AIds[I]) then
        Inc(Result, Length(Rows[J].Body));
end;

procedure TestCaps;
var
  Backend: IBrainBackend;
  I: Integer;
  Mem: TBrainMemory;
  Text: string;
  Ids: TBrainPromptIdArray;
  Body: string;
  SumLen: Integer;
begin
  Backend := CreateBrainBackend;
  EnableBrainWsA;
  Body := StringOfChar('x', 200);
  for I := 1 to 20 do begin
    Mem := MakeApprovedMemory(Format('mem-cap-%d', [I]), 'workspace', 'procedural', Body,
      Format('2026-01-%02dT00:00:00Z', [I]));
    AddApproved(Backend, 'wsA', Mem);
  end;
  Text := SelectText(Backend, 'wsA', Ids);
  if Length(Ids) > 12 then
    Fail('more than 12 ids');
  SumLen := SumIncludedBodyLen(Backend, 'wsA', Ids);
  if SumLen > 1200 then
    Fail('body chars exceed 1200');
end;

procedure TestIsolation;
var
  Backend: IBrainBackend;
  Text: string;
  Ids: TBrainPromptIdArray;
begin
  Backend := CreateBrainBackend;
  EnableBrainWsA;
  TAppDatabase.GlobalSettings.SetString('brain.enabled.wsB', '1');
  AddApproved(Backend, 'wsB', MakeApprovedMemory('mem-b-only', 'workspace', 'procedural',
    'WsBIsolation927', '2026-01-02T00:00:00Z'));
  Text := SelectText(Backend, 'wsA', Ids);
  if Pos('WsBIsolation927', Text) > 0 then
    Fail('wsB memory in wsA select');
end;

procedure TestTraceNoteAndOrder;
var
  Backend: IBrainBackend;
  Note: string;
  Ids: TBrainPromptIdArray;
  Text: string;
  PSem, PProc: Integer;
begin
  Note := BrainTraceNote([]);
  if Note <> '' then
    Fail('empty trace note');
  SetLength(Ids, 2);
  Ids[0] := 'a';
  Ids[1] := 'b';
  Note := BrainTraceNote(Ids);
  if Note <> 'brain_memories:a,b' then
    Fail('trace note: ' + Note);

  Backend := CreateBrainBackend;
  EnableBrainWsA;
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-proc', 'workspace', 'procedural',
    'ProcShort', '2026-01-03T00:00:00Z'));
  AddApproved(Backend, 'wsA', MakeApprovedMemory('mem-sem', 'workspace', 'semantic',
    'SemShort', '2026-01-02T00:00:00Z'));
  Text := SelectText(Backend, 'wsA', Ids);
  PSem := Pos('SemShort', Text);
  PProc := Pos('ProcShort', Text);
  if (PSem = 0) or (PProc = 0) or (PSem > PProc) then
    Fail('semantic should appear before procedural');
end;

begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenGlobal;
  try
    TAppDatabase.OpenWorkspace('wsA');
    TAppDatabase.OpenWorkspace('wsB');
    TestApprovedAndCandidate;
    TestUserScopePrefix;
    TestSupersede;
    TestDeleteAndDisabled;
    TestSystemPromptSeparation;
    TestReviewerNotGranted;
    TestTraceNoteAndOrder;
    TestCaps;
    TestIsolation;
    WriteLn('Brain retrieval tests passed.');
  finally
    TAppDatabase.CloseWorkspace('wsB');
    TAppDatabase.CloseWorkspace('wsA');
    TAppDatabase.CloseGlobal;
  end;
end.