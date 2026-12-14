unit uTraceExport;

{$mode ObjFPC}{$H+}

interface

uses
  uRepositoryInterfaces;

// Best-effort export redaction; only the patterns below, not every password.
function RedactForExport(const S: string): string;

function ExportTraceMarkdown(ARepo: IExecutionTraceRepository; const ATraceId: string;
  out AMarkdown: string; out AError: string): Boolean;

implementation

uses
  SysUtils, Classes, RegExpr;

function IsSecretWhitespace(C: Char): Boolean;
begin
  Result := (C = ' ') or (C = #9) or (C = #10) or (C = #13);
end;

procedure RedactLcaSecPrefix(var S: string);
const
  PREFIX = 'lca-sec:v2:';
var
  P, I, N, L: Integer;
begin
  L := Length(PREFIX);
  P := 1;
  while P <= Length(S) do begin
    if Copy(S, P, L) = PREFIX then begin
      I := P + L;
      while (I <= Length(S)) and not IsSecretWhitespace(S[I]) do
        Inc(I);
      Delete(S, P, I - P);
      Insert('[redacted-secret]', S, P);
      P := P + Length('[redacted-secret]');
    end else
      Inc(P);
  end;
end;

procedure RegexReplaceAll(var S: string; const APattern, AReplace: string;
  ACaseInsensitive: Boolean);
var
  R: TRegExpr;
begin
  if S = '' then Exit;
  R := TRegExpr.Create;
  try
    R.ModifierI := ACaseInsensitive;
    R.Expression := APattern;
    if not R.Exec(S) then Exit;
    S := R.Replace(S, AReplace, True);
  finally
    R.Free;
  end;
end;

function RedactForExport(const S: string): string;
begin
  Result := S;
  RedactLcaSecPrefix(Result);
  RegexReplaceAll(Result, '"api_key"\s*:\s*"[^"]*"', '"api_key":"[redacted]"', False);
  RegexReplaceAll(Result, '"apiKey"\s*:\s*"[^"]*"', '"apiKey":"[redacted]"', False);
  RegexReplaceAll(Result,
    'Authorization\s*:\s*Bearer\s+\S+',
  'Authorization: Bearer [redacted]',
    True);
  RegexReplaceAll(Result,
    '"[Aa]uthorization"\s*:\s*"Bearer [^"]*"',
  'Authorization: Bearer [redacted]',
    False);
  RegexReplaceAll(Result, 'sk-[A-Za-z0-9]{12,}', '[redacted-key]', False);
end;

procedure AppendFencedBlock(SB: TStringBuilder; const ALang, ABody: string);
begin
  SB.AppendLine('```' + ALang);
  SB.AppendLine(ABody);
  SB.AppendLine('```');
  SB.AppendLine;
end;

function ExportTraceMarkdown(ARepo: IExecutionTraceRepository; const ATraceId: string;
  out AMarkdown: string; out AError: string): Boolean;
var
  SessionId, CreatedAt: string;
  Rows: TTraceEntryRows;
  SB: TStringBuilder;
  I: Integer;
  Row: TTraceEntryRow;
  Payload, Args, Outp: string;
begin
  Result := False;
  AMarkdown := '';
  AError := '';
  if (ARepo = nil) or (ATraceId = '') then begin
    AError := 'Trace not found';
    Exit;
  end;
  if not ARepo.FindTrace(ATraceId, SessionId, CreatedAt) then begin
    AError := 'Trace not found';
    Exit;
  end;
  ARepo.LoadEntries(ATraceId, Rows);
  SB := TStringBuilder.Create;
  try
    SB.AppendLine('# Execution trace ' + RedactForExport(ATraceId));
    SB.AppendLine;
    SB.AppendLine('Session: ' + RedactForExport(SessionId));
    SB.AppendLine;
    for I := 0 to High(Rows) do begin
      Row := Rows[I];
      SB.Append('## ');
      SB.Append(RedactForExport(Row.Kind));
      SB.Append(' · seq ');
      SB.Append(IntToStr(Row.Seq));
      SB.Append(' · ');
      SB.AppendLine(RedactForExport(Row.CreatedAt));
      SB.AppendLine;
      if Trim(RedactForExport(Row.SummaryText)) <> '' then begin
        SB.AppendLine(RedactForExport(Row.SummaryText));
        SB.AppendLine;
      end;
      if Trim(Row.AgentRoleId) <> '' then
        SB.AppendLine('Role: ' + RedactForExport(Row.AgentRoleId));
      if Trim(Row.Stage) <> '' then
        SB.AppendLine('Stage: ' + RedactForExport(Row.Stage));
      if Row.PlanRevision <> 0 then
        SB.AppendLine('Plan revision: ' + IntToStr(Row.PlanRevision));
      if (Trim(Row.AgentRoleId) <> '') or (Trim(Row.Stage) <> '') or (Row.PlanRevision <> 0) then
        SB.AppendLine;
      Payload := RedactForExport(Row.PayloadText);
      SB.AppendLine('### Payload');
      SB.AppendLine;
      AppendFencedBlock(SB, 'text', Payload);
      Args := RedactForExport(Row.ToolArgsJson);
      SB.AppendLine('### Input (arguments)');
      SB.AppendLine;
      AppendFencedBlock(SB, 'json', Args);
      Outp := RedactForExport(Row.ToolOutputJson);
      SB.AppendLine('### Output');
      SB.AppendLine;
      AppendFencedBlock(SB, 'json', Outp);
    end;
    AMarkdown := SB.ToString;
  finally
    SB.Free;
  end;
  Result := True;
end;

end.