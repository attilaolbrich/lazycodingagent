unit uTraceReplay;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, StrUtils, uAgentExecutionLog, uRepositoryInterfaces, uAgentTypes;

function SaveTraceEntrySafely(ARepo: IExecutionTraceRepository; const ATraceId: string;
  AEntry: TExecutionLogEntry; out AError: string; const ARoleId: string = '';
  const AStage: string = ''; ARevision: Integer = 0): Boolean;

function LoadTraceForDisplay(ARepo: IExecutionTraceRepository; const ATraceId: string;
  ALog: TAgentExecutionLog): Boolean;

type
  TTraceLogSink = class
  private
    FRepo: IExecutionTraceRepository;
    FRoleId: string;
    FStage: string;
    FPlanRevision: Integer;
    function ParseStepFromCaption(const ACaption: string; out AStep, AMaxSteps: Integer): Boolean;
    procedure MapEntry(AEntry: TExecutionLogEntry; out ARow: TTraceEntryRow);
  public
    constructor Create(ARepo: IExecutionTraceRepository);
    procedure SetTraceContext(const ARoleId, AStage: string; ARevision: Integer);
    procedure WriteEntry(const ATraceId: string; AEntry: TExecutionLogEntry);
  end;

implementation

function EntryKindToDb(AKind: TExecutionLogKind): string;
begin
  case AKind of
    elUserPrompt: Result := 'user_prompt';
    elToolExecution: Result := 'tool';
    elAssistantResponse: Result := 'assistant';
    elLlmWire: Result := 'llm_wire';
  else
    Result := '';
  end;
end;

function DbKindKnown(const AKind: string): Boolean;
begin
  Result := (AKind = 'user_prompt') or (AKind = 'tool') or (AKind = 'assistant') or
    (AKind = 'llm_wire');
end;

constructor TTraceLogSink.Create(ARepo: IExecutionTraceRepository);
begin
  inherited Create;
  FRepo := ARepo;
  FRoleId := '';
  FStage := '';
  FPlanRevision := 0;
end;

procedure TTraceLogSink.SetTraceContext(const ARoleId, AStage: string; ARevision: Integer);
begin
  FRoleId := ARoleId;
  FStage := AStage;
  FPlanRevision := ARevision;
end;

function TTraceLogSink.ParseStepFromCaption(const ACaption: string;
  out AStep, AMaxSteps: Integer): Boolean;
var
  P, Rest, SlashPart: string;
  I: Integer;
begin
  Result := False;
  AStep := 0;
  AMaxSteps := 0;
  if not StartsText('Step ', ACaption) then
    Exit;
  Rest := Copy(ACaption, 6, MaxInt);
  I := Pos('/', Rest);
  if I <= 0 then
    Exit;
  P := Copy(Rest, 1, I - 1);
  if not TryStrToInt(Trim(P), AStep) then
    Exit;
  SlashPart := Copy(Rest, I + 1, MaxInt);
  I := Pos(' · ', SlashPart);
  if I <= 0 then
    Exit;
  P := Copy(SlashPart, 1, I - 1);
  if not TryStrToInt(Trim(P), AMaxSteps) then
    Exit;
  Result := True;
end;

procedure TTraceLogSink.MapEntry(AEntry: TExecutionLogEntry; out ARow: TTraceEntryRow);
begin
  FillChar(ARow, SizeOf(ARow), 0);
  ARow.Seq := 0;
  ARow.Kind := EntryKindToDb(AEntry.Kind);
  ARow.CreatedAt := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', AEntry.Timestamp);
  ARow.SummaryText := AEntry.Caption;
  ARow.ToolName := '';
  ARow.ToolArgsJson := '';
  ARow.ToolOutputJson := '';
  ARow.ToolSuccess := False;
  if not ParseStepFromCaption(AEntry.Caption, ARow.Step, ARow.MaxSteps) then begin
    ARow.Step := 0;
    ARow.MaxSteps := 0;
  end;
  case AEntry.Kind of
    elUserPrompt:
      ARow.PayloadText := AEntry.UserOrResponseText;
    elToolExecution:
      begin
        ARow.PayloadText := AEntry.ToolOutputJson;
        ARow.ToolName := AEntry.ToolName;
        ARow.ToolArgsJson := AEntry.ToolArgsJson;
        ARow.ToolOutputJson := AEntry.ToolOutputJson;
        ARow.ToolSuccess := AEntry.ToolSuccess;
      end;
    elAssistantResponse:
      ARow.PayloadText := AEntry.UserOrResponseText;
    elLlmWire:
      ARow.PayloadText := AEntry.RawRequestJson + LineEnding + AEntry.RawResponseJson;
  end;
  ARow.AgentRoleId := FRoleId;
  ARow.Stage := FStage;
  ARow.PlanRevision := FPlanRevision;
end;

procedure TTraceLogSink.WriteEntry(const ATraceId: string; AEntry: TExecutionLogEntry);
var
  Row: TTraceEntryRow;
begin
  if (FRepo = nil) or (AEntry = nil) or (ATraceId = '') then
    Exit;
  if EntryKindToDb(AEntry.Kind) = '' then
    Exit;
  MapEntry(AEntry, Row);
  FRepo.AppendEntry(ATraceId, Row);
end;

function SaveTraceEntrySafely(ARepo: IExecutionTraceRepository; const ATraceId: string;
  AEntry: TExecutionLogEntry; out AError: string; const ARoleId: string;
  const AStage: string; ARevision: Integer): Boolean;
var
  Sink: TTraceLogSink;
begin
  Result := False;
  AError := '';
  if (ARepo = nil) or (ATraceId = '') or (AEntry = nil) then begin
    AError := 'Execution trace was not saved';
    Exit;
  end;
  Sink := TTraceLogSink.Create(ARepo);
  try
    Sink.SetTraceContext(ARoleId, AStage, ARevision);
    try
      Sink.WriteEntry(ATraceId, AEntry);
      Result := True;
    except
      on E: Exception do
        AError := E.Message;
    end;
  finally
    Sink.Free;
  end;
end;

function LoadTraceForDisplay(ARepo: IExecutionTraceRepository; const ATraceId: string;
  ALog: TAgentExecutionLog): Boolean;
var
  Rows: TTraceEntryRows;
  SessionId, CreatedAt: string;
  Row: TTraceEntryRow;
  EmptyTools: TToolCallArray;
  EmptyFailures: array of string;
  I, Idx: Integer;
  LogEntry: TExecutionLogEntry;
begin
  Result := False;
  if (ARepo = nil) or (ALog = nil) then
    Exit;
  if not ARepo.FindTrace(ATraceId, SessionId, CreatedAt) then
    Exit;
  ALog.Clear;
  ARepo.LoadEntries(ATraceId, Rows);
  SetLength(EmptyTools, 0);
  SetLength(EmptyFailures, 0);
  for I := 0 to High(Rows) do begin
    Row := Rows[I];
    if not DbKindKnown(Row.Kind) then
      Continue;
  Idx := -1;
    if Row.Kind = 'user_prompt' then
      Idx := ALog.AddUserPrompt(Row.PayloadText, '')
    else if Row.Kind = 'tool' then
      Idx := ALog.AddTool(Row.ToolName, Row.ToolArgsJson, Row.ToolOutputJson, '', Row.ToolSuccess,
        Row.Step, Row.MaxSteps)
    else if Row.Kind = 'assistant' then
      Idx := ALog.AddAssistant(Row.PayloadText, '', EmptyTools, Row.Step, Row.MaxSteps)
    else if Row.Kind = 'llm_wire' then
      Idx := ALog.AddLlmWire(Row.PayloadText, '', EmptyTools, EmptyFailures, Row.Step,
        Row.MaxSteps);
    if Idx >= 0 then begin
      LogEntry := ALog.Entry(Idx);
      LogEntry.AgentRoleId := Row.AgentRoleId;
      LogEntry.Stage := Row.Stage;
      LogEntry.PlanRevision := Row.PlanRevision;
    end;
  end;
  Result := True;
end;

end.