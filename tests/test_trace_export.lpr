program test_trace_export;

{$mode objfpc}{$H+}

uses
  SysUtils, uAppDatabase, uRepositoryInterfaces, uTraceExport;

const
  FIXTURE_PAYLOAD =
    'print(''hello'') lca-sec:v2:aabbcc "api_key":"super-secret" ' +
    'Authorization: Bearer abc.def.ghi sk-1234567890abcdef';

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-exporttest-' +
    IntToStr(GetProcessID);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

procedure TestExportFixture;
const
  WsId = 'test-ws-export';
var
  Repo: IExecutionTraceRepository;
  TraceId: string;
  Row: TTraceEntryRow;
  Md, Err: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    TraceId := Repo.StartTrace('sess-export');
    FillChar(Row, SizeOf(Row), 0);
    Row.Seq := 0;
    Row.Kind := 'user_prompt';
    Row.PayloadText := FIXTURE_PAYLOAD;
    Row.AgentRoleId := 'role-reviewer';
    Row.Stage := 'review';
    Row.PlanRevision := 2;
    Repo.AppendEntry(TraceId, Row);
    if not ExportTraceMarkdown(Repo, TraceId, Md, Err) then
      Fail('Export should succeed: ' + Err);
    if Pos('[redacted', Md) = 0 then
      Fail('Markdown should contain [redacted');
    if Pos('print(''hello'')', Md) = 0 then
      Fail('Harmless hello text should remain');
    if Pos('super-secret', Md) > 0 then
      Fail('super-secret leaked');
    if Pos('aabbcc', Md) > 0 then
      Fail('aabbcc leaked');
    if Pos('abc.def.ghi', Md) > 0 then
      Fail('bearer token leaked');
    if Pos('sk-1234567890abcdef', Md) > 0 then
      Fail('sk- key leaked');
    if Pos('role-reviewer', Md) = 0 then
      Fail('export missing role-reviewer');
    if Pos('Stage: review', Md) = 0 then
      Fail('export missing Stage: review');
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;
end;

procedure TestUnknownTrace;
const
  WsId = 'test-ws-export-2';
var
  Repo: IExecutionTraceRepository;
  Md, Err: string;
begin
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Repo := TAppDatabase.ExecutionTraces(WsId);
    Md := 'marker';
    if ExportTraceMarkdown(Repo, 'missing-trace', Md, Err) then
      Fail('missing trace should fail');
    if Err <> 'Trace not found' then
      Fail('Expected Trace not found, got: ' + Err);
    if (Pos('super-secret', Md) > 0) or (Pos('aabbcc', Md) > 0) then
      Fail('markdown must not contain fixture secrets');
  finally
    TAppDatabase.CloseWorkspace(WsId);
    TAppDatabase.ClearConfigRootOverride;
  end;
end;

begin
  TestExportFixture;
  TestUnknownTrace;
  WriteLn('Trace export tests passed.');
end.