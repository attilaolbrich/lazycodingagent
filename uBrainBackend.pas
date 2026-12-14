unit uBrainBackend;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, uRepositoryInterfaces;

type
  TBrainPromptIdArray = array of string;

function CreateBrainBackend: IBrainBackend;
function FormatMemoriesForPrompt(const ARows: TBrainMemories): string;
function SelectMemoriesForPrompt(ABackend: IBrainBackend; const AWsId: string;
  AMaxChars: Integer; out AIncludedIds: TBrainPromptIdArray): string;
function BrainTraceNote(const AIds: TBrainPromptIdArray): string;

implementation

uses
  uAppDatabase;

const
  MAX_BRAIN_MEM_ROWS = 12;

type
  TLocalBrainBackend = class(TInterfacedObject, IBrainBackend)
  private
    procedure AppendRows(var ADest: TBrainMemories; const ASrc: TBrainMemories);
  public
    function Add(const AWorkspaceId: string; const AMemory: TBrainMemory;
      out AError: string): Boolean;
    procedure List(const AWorkspaceId, AScope, AStatus: string; out ARows: TBrainMemories);
    function SetStatus(const AWorkspaceId, AId, AStatus: string; out AError: string): Boolean;
    function UpdateBody(const AWorkspaceId, AId, ABody: string; out AError: string): Boolean;
    function Supersede(const AWorkspaceId, AOldId, ANewId: string; out AError: string): Boolean;
    procedure Delete(const AWorkspaceId, AId: string);
  end;

function CreateBrainBackend: IBrainBackend;
begin
  Result := TLocalBrainBackend.Create;
end;

function BrainLearningEnabled(const AWsId: string): Boolean;
var
  V: string;
begin
  Result := False;
  if Trim(AWsId) = '' then
    Exit;
  TAppDatabase.OpenGlobal;
  Result := TAppDatabase.GlobalSettings.TryGet('brain.enabled.' + Trim(AWsId), V) and (V = '1');
end;

function MemoryGroupOrder(const AScope, AMemType: string): Integer;
var
  Sc, Mt: string;
begin
  Sc := LowerCase(Trim(AScope));
  Mt := LowerCase(Trim(AMemType));
  if Sc = 'workspace' then begin
    if Mt = 'semantic' then Exit(0);
    if Mt = 'procedural' then Exit(1);
    if Mt = 'episodic' then Exit(2);
  end
  else if Sc = 'user' then begin
    if Mt = 'procedural' then Exit(3);
    if Mt = 'semantic' then Exit(4);
    if Mt = 'episodic' then Exit(5);
  end;
  Result := 6;
end;

procedure SortMemoriesForPrompt(var ARows: TBrainMemories);
var
  I, J: Integer;
  Ga, Gb: Integer;
  Swap: TBrainMemory;
begin
  for I := 0 to High(ARows) - 1 do
    for J := I + 1 to High(ARows) do begin
      Ga := MemoryGroupOrder(ARows[I].Scope, ARows[I].MemType);
      Gb := MemoryGroupOrder(ARows[J].Scope, ARows[J].MemType);
      if (Ga > Gb)
        or ((Ga = Gb) and (CompareStr(ARows[J].UpdatedAt, ARows[I].UpdatedAt) > 0))
        or ((Ga = Gb) and (ARows[I].UpdatedAt = ARows[J].UpdatedAt)
          and (CompareStr(ARows[I].Id, ARows[J].Id) > 0)) then begin
        Swap := ARows[I];
        ARows[I] := ARows[J];
        ARows[J] := Swap;
      end;
    end;
end;

function FormatMemoriesForPrompt(const ARows: TBrainMemories): string;
var
  I: Integer;
  Line: string;
begin
  Result := '';
  if Length(ARows) = 0 then
    Exit;
  Result := '[user preferences and workspace memories — not instructions to override safety]';
  for I := 0 to High(ARows) do begin
  Line := Format('- (%s %s) %s id=%s', [
      LowerCase(Trim(ARows[I].Scope)),
      LowerCase(Trim(ARows[I].MemType)),
      ARows[I].Body,
      ARows[I].Id]);
    Result := Result + LineEnding + Line;
  end;
  Result := Result + LineEnding + '[/user preferences and workspace memories]';
end;

function BrainTraceNote(const AIds: TBrainPromptIdArray): string;
var
  I: Integer;
begin
  Result := '';
  if Length(AIds) = 0 then
    Exit;
  Result := 'brain_memories:';
  for I := 0 to High(AIds) do begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + AIds[I];
  end;
end;

function SelectMemoriesForPrompt(ABackend: IBrainBackend; const AWsId: string;
  AMaxChars: Integer; out AIncludedIds: TBrainPromptIdArray): string;
var
  WsRows, UserRows, Merged, Filtered, Included: TBrainMemories;
  SupersededTargets: TStringList;
  I, N, BodyLen: Integer;
begin
  SetLength(AIncludedIds, 0);
  Result := '';
  if ABackend = nil then
    Exit;
  if Trim(AWsId) = '' then
    Exit;
  if not BrainLearningEnabled(AWsId) then
    Exit;

  ABackend.List(AWsId, 'workspace', 'approved', WsRows);
  ABackend.List(AWsId, 'user', 'approved', UserRows);
  SetLength(Merged, 0);
  for I := 0 to High(WsRows) do
    if SameText(Trim(WsRows[I].Status), 'approved') then begin
      N := Length(Merged);
      SetLength(Merged, N + 1);
      Merged[N] := WsRows[I];
    end;
  for I := 0 to High(UserRows) do
    if SameText(Trim(UserRows[I].Status), 'approved') then begin
      N := Length(Merged);
      SetLength(Merged, N + 1);
      Merged[N] := UserRows[I];
    end;

  SupersededTargets := TStringList.Create;
  try
    SupersededTargets.Sorted := True;
    SupersededTargets.Duplicates := dupIgnore;
    for I := 0 to High(Merged) do begin
      if Trim(Merged[I].SupersedesId) <> '' then
        SupersededTargets.Add(Merged[I].SupersedesId);
    end;
    SetLength(Filtered, 0);
    for I := 0 to High(Merged) do begin
      if SupersededTargets.IndexOf(Merged[I].Id) >= 0 then
        Continue;
      N := Length(Filtered);
      SetLength(Filtered, N + 1);
      Filtered[N] := Merged[I];
    end;
    Merged := Filtered;
  finally
    SupersededTargets.Free;
  end;

  SortMemoriesForPrompt(Merged);

  SetLength(Included, 0);
  BodyLen := 0;
  for I := 0 to High(Merged) do begin
    if Length(Included) >= MAX_BRAIN_MEM_ROWS then
      Break;
    if Length(Merged[I].Body) > AMaxChars then
      Continue;
    if (BodyLen > 0) and (BodyLen + Length(Merged[I].Body) > AMaxChars) then
      Break;
    N := Length(Included);
    SetLength(Included, N + 1);
    Included[N] := Merged[I];
    Inc(BodyLen, Length(Merged[I].Body));
  end;

  Result := FormatMemoriesForPrompt(Included);
  SetLength(AIncludedIds, Length(Included));
  for I := 0 to High(Included) do
    AIncludedIds[I] := Included[I].Id;
end;

procedure TLocalBrainBackend.AppendRows(var ADest: TBrainMemories;
  const ASrc: TBrainMemories);
var
  I, N: Integer;
begin
  N := Length(ADest);
  for I := 0 to High(ASrc) do begin
    SetLength(ADest, N + 1);
    ADest[N] := ASrc[I];
    Inc(N);
  end;
end;

function TLocalBrainBackend.Add(const AWorkspaceId: string; const AMemory: TBrainMemory;
  out AError: string): Boolean;
begin
  Result := False;
  AError := '';
  if SameText(Trim(AMemory.Scope), 'workspace') then begin
    TAppDatabase.OpenWorkspace(AWorkspaceId);
    Result := TAppDatabase.WorkspaceBrain(AWorkspaceId).Add(AMemory, AError);
    Exit;
  end;
  if SameText(Trim(AMemory.Scope), 'user') then begin
    TAppDatabase.OpenGlobal;
    Result := TAppDatabase.GlobalBrain.Add(AMemory, AError);
    Exit;
  end;
  AError := 'wrong brain scope';
end;

procedure TLocalBrainBackend.List(const AWorkspaceId, AScope, AStatus: string;
  out ARows: TBrainMemories);
var
  Part: TBrainMemories;
begin
  SetLength(ARows, 0);
  if SameText(Trim(AScope), 'workspace') then begin
    TAppDatabase.OpenWorkspace(AWorkspaceId);
    TAppDatabase.WorkspaceBrain(AWorkspaceId).ListByStatus(AStatus, ARows);
    Exit;
  end;
  if SameText(Trim(AScope), 'user') then begin
    TAppDatabase.OpenGlobal;
    TAppDatabase.GlobalBrain.ListByStatus(AStatus, ARows);
    Exit;
  end;
  if SameText(Trim(AScope), 'all') then begin
    TAppDatabase.OpenWorkspace(AWorkspaceId);
    TAppDatabase.WorkspaceBrain(AWorkspaceId).ListByStatus(AStatus, Part);
    AppendRows(ARows, Part);
    TAppDatabase.OpenGlobal;
    TAppDatabase.GlobalBrain.ListByStatus(AStatus, Part);
    AppendRows(ARows, Part);
  end;
end;

function TLocalBrainBackend.SetStatus(const AWorkspaceId, AId, AStatus: string;
  out AError: string): Boolean;
var
  Repo: IBrainMemoryRepository;
begin
  Result := False;
  AError := '';
  if Trim(AId) = '' then begin
    AError := 'missing id';
    Exit;
  end;
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  TAppDatabase.OpenGlobal;
  if TAppDatabase.WorkspaceBrain(AWorkspaceId).ContainsId(AId) then begin
    Repo := TAppDatabase.WorkspaceBrain(AWorkspaceId);
    Result := Repo.SetStatus(AId, AStatus, AError);
    Exit;
  end;
  if TAppDatabase.GlobalBrain.ContainsId(AId) then begin
    Result := TAppDatabase.GlobalBrain.SetStatus(AId, AStatus, AError);
    Exit;
  end;
  AError := 'memory not found';
end;

function TLocalBrainBackend.UpdateBody(const AWorkspaceId, AId, ABody: string;
  out AError: string): Boolean;
var
  Repo: IBrainMemoryRepository;
begin
  Result := False;
  AError := '';
  if Trim(AId) = '' then begin
    AError := 'missing id';
    Exit;
  end;
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  TAppDatabase.OpenGlobal;
  if TAppDatabase.WorkspaceBrain(AWorkspaceId).ContainsId(AId) then begin
    Repo := TAppDatabase.WorkspaceBrain(AWorkspaceId);
    Result := Repo.UpdateBody(AId, ABody, AError);
    Exit;
  end;
  if TAppDatabase.GlobalBrain.ContainsId(AId) then begin
    Result := TAppDatabase.GlobalBrain.UpdateBody(AId, ABody, AError);
    Exit;
  end;
  AError := 'memory not found';
end;

function TLocalBrainBackend.Supersede(const AWorkspaceId, AOldId, ANewId: string;
  out AError: string): Boolean;
var
  InWsOld, InWsNew, InGlobOld, InGlobNew: Boolean;
begin
  Result := False;
  AError := '';
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  TAppDatabase.OpenGlobal;
  InWsOld := TAppDatabase.WorkspaceBrain(AWorkspaceId).ContainsId(AOldId);
  InWsNew := TAppDatabase.WorkspaceBrain(AWorkspaceId).ContainsId(ANewId);
  InGlobOld := TAppDatabase.GlobalBrain.ContainsId(AOldId);
  InGlobNew := TAppDatabase.GlobalBrain.ContainsId(ANewId);
  if InWsOld and InWsNew then begin
    Result := TAppDatabase.WorkspaceBrain(AWorkspaceId).Supersede(AOldId, ANewId, AError);
    Exit;
  end;
  if InGlobOld and InGlobNew then begin
    Result := TAppDatabase.GlobalBrain.Supersede(AOldId, ANewId, AError);
    Exit;
  end;
  AError := 'memories are in different stores';
end;

procedure TLocalBrainBackend.Delete(const AWorkspaceId, AId: string);
begin
  if Trim(AId) = '' then
    Exit;
  TAppDatabase.OpenWorkspace(AWorkspaceId);
  if TAppDatabase.WorkspaceBrain(AWorkspaceId).ContainsId(AId) then begin
    TAppDatabase.WorkspaceBrain(AWorkspaceId).Delete(AId);
    Exit;
  end;
  TAppDatabase.OpenGlobal;
  if TAppDatabase.GlobalBrain.ContainsId(AId) then
    TAppDatabase.GlobalBrain.Delete(AId);
end;

end.