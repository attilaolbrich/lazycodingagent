unit uBrainExtract;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, uRepositoryInterfaces;

type
  TStringArray = array of string;

function ProposeCandidates(const AUserText, AAssistantText: string;
  out ABodies: TStringArray): Integer;

procedure MaybeProposeBrainCandidates(const AWsId, AUser, AAssistant, ATraceId: string); overload;
procedure MaybeProposeBrainCandidates(const AWsId, AUser, AAssistant, ATraceId: string;
  ABackend: IBrainBackend); overload;

procedure EnqueueBrainProposeJob(const AWsId, AUser, AAssistant, ATraceId: string);
procedure RunBrainProposeAnonymousWorker;

implementation

uses
  uAppDatabase, uBrainBackend;

type
  PBrainProposeJob = ^TBrainProposeJob;
  TBrainProposeJob = record
    WsId, User, Assistant, Trace: string;
  end;

var
  BrainProposeLock: TCriticalSection;
  BrainProposeJob: PBrainProposeJob;

const
  REMEMBER_PREFIX = 'remember that ';
  MAX_BRAIN_BODY = 500;

procedure EnqueueBrainProposeJob(const AWsId, AUser, AAssistant, ATraceId: string);
var
  Job: PBrainProposeJob;
begin
  New(Job);
  Job^.WsId := AWsId;
  Job^.User := AUser;
  Job^.Assistant := AAssistant;
  Job^.Trace := ATraceId;
  BrainProposeLock.Enter;
  try
    BrainProposeJob := Job;
  finally
    BrainProposeLock.Leave;
  end;
end;

procedure RunBrainProposeAnonymousWorker;
var
  Job: PBrainProposeJob;
begin
  BrainProposeLock.Enter;
  try
    Job := BrainProposeJob;
    BrainProposeJob := nil;
  finally
    BrainProposeLock.Leave;
  end;
  if Job = nil then
    Exit;
  try
    MaybeProposeBrainCandidates(Job^.WsId, Job^.User, Job^.Assistant, Job^.Trace);
  finally
    Dispose(Job);
  end;
end;

function LooksLikeSecret(const ABody: string): Boolean;
var
  Low: string;
  I, N, Start: Integer;
  Ch: Char;
begin
  Result := False;
  if Trim(ABody) = '' then
    Exit;
  Low := LowerCase(ABody);
  if Pos('api_key', Low) > 0 then Exit(True);
  if Pos('api key', Low) > 0 then Exit(True);
  if Pos('bearer ', Low) > 0 then Exit(True);
  if Pos('lca-sec:v2:', Low) > 0 then Exit(True);
  I := 1;
  while I <= Length(Low) do begin
    if Copy(Low, I, 3) = 'sk-' then begin
      Start := I + 3;
      N := 0;
      while (Start <= Length(Low)) and (N < 8) do begin
        Ch := Low[Start];
        if (Ch = ' ') or (Ch = #9) or (Ch = #10) or (Ch = #13) then
          Break;
        Inc(N);
        Inc(Start);
      end;
      if N >= 8 then
        Exit(True);
    end;
    Inc(I);
  end;
end;

function TrimRememberBody(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do begin
    if (Result[I] = '.') or (Result[I] = #10) or (Result[I] = #13) then begin
      Result := Trim(Copy(Result, 1, I - 1));
      Break;
    end;
  end;
  Result := Trim(Result);
  if Length(Result) > MAX_BRAIN_BODY then
    SetLength(Result, MAX_BRAIN_BODY);
end;

function ExtractRememberBody(const AUserText: string): string;
var
  LowUser: string;
  P, Start: Integer;
begin
  Result := '';
  LowUser := LowerCase(AUserText);
  P := Pos(REMEMBER_PREFIX, LowUser);
  if P = 0 then
    Exit;
  Start := P + Length(REMEMBER_PREFIX);
  if Start > Length(AUserText) then
    Exit;
  Result := TrimRememberBody(Copy(AUserText, Start, MaxInt));
end;

function BrainEnabledForWorkspace(const AWsId: string): Boolean;
var
  V: string;
begin
  Result := False;
  if Trim(AWsId) = '' then
    Exit;
  TAppDatabase.OpenGlobal;
  Result := TAppDatabase.GlobalSettings.TryGet('brain.enabled.' + Trim(AWsId), V) and (V = '1');
end;

function ProposeCandidates(const AUserText, AAssistantText: string;
  out ABodies: TStringArray): Integer;
var
  Body: string;
begin
  SetLength(ABodies, 0);
  if (Trim(AUserText) <> '') and (Trim(AAssistantText) <> '') then ; // no auto-summary
  Body := ExtractRememberBody(AUserText);
  if Body = '' then
    Exit(0);
  if LooksLikeSecret(Body) then
    Exit(0);
  SetLength(ABodies, 1);
  ABodies[0] := Body;
  Result := 1;
end;

procedure MaybeProposeBrainCandidates(const AWsId, AUser, AAssistant, ATraceId: string;
  ABackend: IBrainBackend);
var
  Bodies: TStringArray;
  I: Integer;
  Mem: TBrainMemory;
  Err: string;
begin
  if ABackend = nil then
    Exit;
  if Trim(AWsId) = '' then
    Exit;
  if not BrainEnabledForWorkspace(AWsId) then
    Exit;
  if ProposeCandidates(AUser, AAssistant, Bodies) = 0 then
    Exit;
  for I := 0 to High(Bodies) do begin
    FillChar(Mem, SizeOf(Mem), 0);
    Mem.Scope := 'workspace';
    Mem.MemType := 'procedural';
    Mem.Status := 'candidate';
    Mem.Body := Bodies[I];
    Mem.Confidence := 0.4;
    Mem.EvidenceTraceId := ATraceId;
    ABackend.Add(AWsId, Mem, Err);
  end;
end;

procedure MaybeProposeBrainCandidates(const AWsId, AUser, AAssistant, ATraceId: string);
begin
  MaybeProposeBrainCandidates(AWsId, AUser, AAssistant, ATraceId, CreateBrainBackend);
end;

initialization
  BrainProposeLock := TCriticalSection.Create;

finalization
  BrainProposeLock.Free;

end.