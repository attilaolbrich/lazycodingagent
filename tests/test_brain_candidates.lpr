program test_brain_candidates;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uBrainBackend, uBrainExtract;

type
  TFakeBrainBackend = class(TInterfacedObject, IBrainBackend)
  public
    AddCount: Integer;
    LastAdded: TBrainMemory;
    function Add(const AWorkspaceId: string; const AMemory: TBrainMemory;
      out AError: string): Boolean;
    procedure List(const AWorkspaceId, AScope, AStatus: string; out ARows: TBrainMemories);
    function SetStatus(const AWorkspaceId, AId, AStatus: string; out AError: string): Boolean;
    function UpdateBody(const AWorkspaceId, AId, ABody: string; out AError: string): Boolean;
    function Supersede(const AWorkspaceId, AOldId, ANewId: string; out AError: string): Boolean;
    procedure Delete(const AWorkspaceId, AId: string);
  end;

function TFakeBrainBackend.Add(const AWorkspaceId: string; const AMemory: TBrainMemory;
  out AError: string): Boolean;
begin
  Result := True;
  AError := '';
  Inc(AddCount);
  LastAdded := AMemory;
end;

procedure TFakeBrainBackend.List(const AWorkspaceId, AScope, AStatus: string;
  out ARows: TBrainMemories);
begin
  SetLength(ARows, 0);
end;

function TFakeBrainBackend.SetStatus(const AWorkspaceId, AId, AStatus: string;
  out AError: string): Boolean;
begin
  Result := False;
  AError := '';
end;

function TFakeBrainBackend.UpdateBody(const AWorkspaceId, AId, ABody: string;
  out AError: string): Boolean;
begin
  Result := True;
  AError := '';
end;

function TFakeBrainBackend.Supersede(const AWorkspaceId, AOldId, ANewId: string;
  out AError: string): Boolean;
begin
  Result := False;
  AError := '';
end;

procedure TFakeBrainBackend.Delete(const AWorkspaceId, AId: string);
begin
end;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-braincand-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

procedure TestEngineHookInSource;
var
  SL: TStringList;
  Path, Text: string;
begin
  Path := ExpandFileName(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    '..' + DirectorySeparator + 'uAgentEngine.pas');
  if not FileExists(Path) then
    Fail('uAgentEngine.pas not found: ' + Path);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Text := SL.Text;
    if Pos('do not call this on the UI thread', Text) = 0 then
      Fail('missing brain hook comment in uAgentEngine.pas');
    if Pos('CreateAnonymousThread', Text) = 0 then
      Fail('missing CreateAnonymousThread in uAgentEngine.pas');
  finally
    SL.Free;
  end;
end;

procedure TestMaybeProposeWithFake;
var
  Fake: TFakeBrainBackend;
  Backend: IBrainBackend;
begin
  Fake := TFakeBrainBackend.Create;
  Backend := Fake;
  Fake.AddCount := 0;
  MaybeProposeBrainCandidates('wsA', 'remember that tests come first', 'ok', '', Backend);
  if Fake.AddCount <> 0 then
    Fail('disabled (missing key) should not add');

  TAppDatabase.GlobalSettings.SetString('brain.enabled.wsA', '0');
  Fake.AddCount := 0;
  MaybeProposeBrainCandidates('wsA', 'remember that tests come first', 'ok', '', Backend);
  if Fake.AddCount <> 0 then
    Fail('brain.enabled=0 should not add');

  TAppDatabase.GlobalSettings.SetString('brain.enabled.wsA', '1');
  Fake.AddCount := 0;
  MaybeProposeBrainCandidates('wsA', 'remember that tests come first', 'ok', '', Backend);
  if Fake.AddCount <> 1 then
    Fail('enabled should add one candidate');
  if Pos('tests come first', Fake.LastAdded.Body) = 0 then
    Fail('body should contain lesson text');
  if Fake.LastAdded.Status <> 'candidate' then
    Fail('status should be candidate');
  if Fake.LastAdded.Scope <> 'workspace' then
    Fail('scope should be workspace');
  if Fake.LastAdded.MemType <> 'procedural' then
    Fail('mem type should be procedural');
  if Abs(Fake.LastAdded.Confidence - 0.4) > 0.001 then
    Fail('confidence should be 0.4');

  Fake.AddCount := 0;
  MaybeProposeBrainCandidates('wsA', 'remember that my api_key is abc', 'ok', '', Backend);
  if Fake.AddCount <> 0 then
    Fail('secret remember line should not add');
end;

procedure TestProposeCandidatesDirect;
var
  Bodies: TStringArray;
  N: Integer;
begin
  N := ProposeCandidates('bearer TOKEN', 'x', Bodies);
  if N <> 0 then
    Fail('bearer alone should yield 0');
  N := ProposeCandidates('lca-sec:v2:abc', 'x', Bodies);
  if N <> 0 then
    Fail('lca-sec alone should yield 0');
  N := ProposeCandidates('remember that sk-12345678', 'x', Bodies);
  if N <> 0 then
    Fail('sk- secret remember should yield 0');
  N := ProposeCandidates('remember that use existing services', 'assistant', Bodies);
  if N <> 1 then
    Fail('normal remember should yield 1');
  N := ProposeCandidates('no phrase here', 'assistant reply', Bodies);
  if N <> 0 then
    Fail('no phrase should yield 0');
end;

procedure TestRealBackendApproveReject;
var
  Backend: IBrainBackend;
  Rows: TBrainMemories;
  Err: string;
  CandId, OrigBody: string;
begin
  Backend := CreateBrainBackend;
  TAppDatabase.GlobalSettings.SetString('brain.enabled.wsA', '1');
  MaybeProposeBrainCandidates('wsA', 'remember that real backend lesson', 'done', 'trace-1');
  Backend.List('wsA', 'workspace', 'candidate', Rows);
  if Length(Rows) <> 1 then
    Fail('expected one candidate after propose');
  CandId := Rows[0].Id;
  if not Backend.SetStatus('wsA', CandId, 'approved', Err) then
    Fail('approve failed: ' + Err);
  Backend.List('wsA', 'workspace', 'candidate', Rows);
  if Length(Rows) <> 0 then
    Fail('candidate list should be empty after approve');
  Backend.List('wsA', 'workspace', 'approved', Rows);
  if Length(Rows) = 0 then
    Fail('approved list should contain memory');

  MaybeProposeBrainCandidates('wsA', 'remember that reject me please', 'ok', '');
  Backend.List('wsA', 'workspace', 'candidate', Rows);
  if Length(Rows) <> 1 then
    Fail('expected reject candidate');
  CandId := Rows[0].Id;
  if not Backend.SetStatus('wsA', CandId, 'rejected', Err) then
    Fail('reject failed: ' + Err);
  Backend.List('wsA', 'workspace', 'candidate', Rows);
  if Length(Rows) <> 0 then
    Fail('candidate list empty after reject');
  if not TAppDatabase.WorkspaceBrain('wsA').ContainsId(CandId) then
    Fail('rejected id should remain in db');

  OrigBody := 'remember that body edit test';
  MaybeProposeBrainCandidates('wsA', OrigBody, 'ok', '');
  Backend.List('wsA', 'workspace', 'candidate', Rows);
  CandId := Rows[0].Id;
  OrigBody := Rows[0].Body;
  if Backend.UpdateBody('wsA', CandId, '', Err) then
    Fail('UpdateBody empty should return false');
  Backend.List('wsA', 'workspace', 'candidate', Rows);
  if Rows[0].Body <> OrigBody then
    Fail('body should be unchanged after failed UpdateBody');
end;

begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenGlobal;
  try
    TAppDatabase.OpenWorkspace('wsA');
    TestEngineHookInSource;
    TestProposeCandidatesDirect;
    TestMaybeProposeWithFake;
    TestRealBackendApproveReject;
    WriteLn('Brain candidate tests passed.');
  finally
    TAppDatabase.CloseWorkspace('wsA');
    TAppDatabase.CloseGlobal;
  end;
end.