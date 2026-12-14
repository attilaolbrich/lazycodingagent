unit uBrainBackend;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uRepositoryInterfaces;

function CreateBrainBackend: IBrainBackend;

implementation

uses
  uAppDatabase;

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
    procedure Delete(const AWorkspaceId, AId: string);
  end;

function CreateBrainBackend: IBrainBackend;
begin
  Result := TLocalBrainBackend.Create;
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