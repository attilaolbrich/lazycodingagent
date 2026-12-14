program test_brain_schema;

{$mode objfpc}{$H+}

uses
  SysUtils, uAppDatabase, uRepositoryInterfaces, uBrainBackend;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-braindb-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function MakeMemory(const AId, AScope, AMemType, ABody, AStatus: string): TBrainMemory;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Id := AId;
  Result.Scope := AScope;
  Result.MemType := AMemType;
  Result.Body := ABody;
  Result.Status := AStatus;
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

function RowsContainBody(const ARows: TBrainMemories; const ABody: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(ARows) do
    if Pos(ABody, ARows[I].Body) > 0 then
      Exit(True);
end;

procedure TestWorkspaceIsolation(const Backend: IBrainBackend);
var
  Rows: TBrainMemories;
  Mem: TBrainMemory;
  Err: string;
begin
  Mem := MakeMemory('mem-a', 'workspace', 'semantic', 'WorkspaceAlphaOnly', 'approved');
  if not Backend.Add('wsA', Mem, Err) then
    Fail('Add mem-a failed: ' + Err);
  Backend.List('wsB', 'workspace', 'approved', Rows);
  if Length(Rows) <> 0 then
    Fail('wsB should not see wsA workspace memory');
  Backend.List('wsA', 'workspace', 'approved', Rows);
  if not RowsContainId(Rows, 'mem-a') then
    Fail('wsA should list mem-a');
  if not RowsContainBody(Rows, 'WorkspaceAlphaOnly') then
    Fail('wsA body missing');
end;

procedure TestUserMemoryGlobalOnly(const Backend: IBrainBackend);
var
  Rows: TBrainMemories;
  Mem: TBrainMemory;
  Err: string;
begin
  Mem := MakeMemory('mem-user', 'user', 'semantic', 'UserBetaOnly', 'approved');
  if not Backend.Add('wsA', Mem, Err) then
    Fail('Add mem-user failed: ' + Err);
  Backend.List('wsA', 'user', 'approved', Rows);
  if not RowsContainId(Rows, 'mem-user') then
    Fail('wsA user list missing mem-user');
  Backend.List('wsB', 'user', 'approved', Rows);
  if not RowsContainId(Rows, 'mem-user') then
    Fail('wsB user list missing mem-user');
  Backend.List('wsA', 'workspace', 'approved', Rows);
  if RowsContainId(Rows, 'mem-user') then
    Fail('mem-user must not appear in workspace list');
  if TAppDatabase.WorkspaceBrain('wsA').ContainsId('mem-user') then
    Fail('mem-user must not be in workspace db');
  if not TAppDatabase.GlobalBrain.ContainsId('mem-user') then
    Fail('mem-user must be in global db');
  if TAppDatabase.GlobalBrain.ContainsId('mem-a') then
    Fail('mem-a must not be in global db');
end;

procedure TestRepositoryRejectsWrongScope;
var
  Mem: TBrainMemory;
  Err: string;
begin
  TAppDatabase.OpenWorkspace('wsA');
  Mem := MakeMemory('mem-wrong-scope', 'user', 'semantic', 'ShouldNotLand', 'approved');
  if TAppDatabase.WorkspaceBrain('wsA').Add(Mem, Err) then
    Fail('workspace repo should reject user scope');
  if Err = '' then
    Fail('expected error for wrong scope');
  if TAppDatabase.WorkspaceBrain('wsA').ContainsId('mem-wrong-scope') then
    Fail('wrong-scope id in workspace db');
  if TAppDatabase.GlobalBrain.ContainsId('mem-wrong-scope') then
    Fail('wrong-scope id in global db');
end;

procedure TestDeleteIsolation(const Backend: IBrainBackend);
var
  Mem: TBrainMemory;
  Err: string;
begin
  Mem := MakeMemory('mem-b', 'workspace', 'semantic', 'WorkspaceBOnly', 'approved');
  if not Backend.Add('wsB', Mem, Err) then
    Fail('Add mem-b failed: ' + Err);
  Backend.Delete('wsA', 'mem-b');
  if not TAppDatabase.WorkspaceBrain('wsB').ContainsId('mem-b') then
    Fail('mem-b should survive delete from wsA context');
  Backend.Delete('wsA', 'mem-a');
  if TAppDatabase.WorkspaceBrain('wsA').ContainsId('mem-a') then
    Fail('mem-a should be deleted from wsA');
end;

procedure TestBadStatus(const Backend: IBrainBackend);
var
  Mem: TBrainMemory;
  Err: string;
begin
  Mem := MakeMemory('mem-bad', 'workspace', 'semantic', 'BadStatusBody', 'nope');
  if Backend.Add('wsA', Mem, Err) then
    Fail('bad status should not insert');
  if TAppDatabase.WorkspaceBrain('wsA').ContainsId('mem-bad') then
    Fail('mem-bad should not exist');
end;

procedure TestListAll(const Backend: IBrainBackend);
var
  Rows: TBrainMemories;
begin
  Backend.List('wsA', 'all', 'approved', Rows);
  if not RowsContainId(Rows, 'mem-a') then
    Fail('all list missing mem-a');
  if not RowsContainId(Rows, 'mem-user') then
    Fail('all list missing mem-user');
  if RowsContainId(Rows, 'mem-b') then
    Fail('all list must not include mem-b');
end;

begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenGlobal;
  try
    TAppDatabase.OpenWorkspace('wsA');
    TAppDatabase.OpenWorkspace('wsB');
    TestWorkspaceIsolation(CreateBrainBackend);
    TestUserMemoryGlobalOnly(CreateBrainBackend);
    TestRepositoryRejectsWrongScope;
    TestBadStatus(CreateBrainBackend);
    TestListAll(CreateBrainBackend);
    TestDeleteIsolation(CreateBrainBackend);
    WriteLn('Brain schema tests passed.');
  finally
    TAppDatabase.CloseWorkspace('wsB');
    TAppDatabase.CloseWorkspace('wsA');
    TAppDatabase.CloseGlobal;
  end;
end.