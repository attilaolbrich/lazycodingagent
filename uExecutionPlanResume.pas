unit uExecutionPlanResume;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

procedure ReconcileExecutionPlans(const AWsId, AWorkspaceRoot: string;
  out AMarkdownError: string);

implementation

uses
  Classes, uAppDatabase, uRepositoryInterfaces, uExecutionPlanMarkdown;

var
  GReconciledWorkspaces: TStringList = nil;

function ReconciledWorkspaces: TStringList;
begin
  if GReconciledWorkspaces = nil then begin
    GReconciledWorkspaces := TStringList.Create;
    GReconciledWorkspaces.Sorted := True;
    GReconciledWorkspaces.Duplicates := dupIgnore;
  end;
  Result := GReconciledWorkspaces;
end;

function PlanMarkdownDir(const APlanId: string): string;
begin
  Result := '.plan/execution/' + APlanId;
end;

procedure ReconcileExecutionPlans(const AWsId, AWorkspaceRoot: string;
  out AMarkdownError: string);
var
  Repo: IExecutionPlanRepository;
  PlanIds, Titles: TStringList;
  I: Integer;
  PlanId: string;
  Tasks: TExecutionTaskRows;
begin
  AMarkdownError := '';
  if Trim(AWsId) = '' then
    Exit;
  if ReconciledWorkspaces.IndexOf(AWsId) >= 0 then
    Exit;
  ReconciledWorkspaces.Add(AWsId);

  TAppDatabase.OpenWorkspace(AWsId);
  Repo := TAppDatabase.ExecutionPlans(AWsId);
  PlanIds := TStringList.Create;
  Titles := TStringList.Create;
  try
    Repo.ListPlans(PlanIds, Titles);
    for I := 0 to PlanIds.Count - 1 do begin
      PlanId := PlanIds[I];
      Repo.ReconcileAfterRestart(PlanId);
      Repo.ListTasks(PlanId, Tasks);
      if Trim(AWorkspaceRoot) = '' then
        Continue;
      try
        WriteExecutionPlanProgress(AWorkspaceRoot, PlanMarkdownDir(PlanId), Tasks);
      except
        on E: Exception do
          AMarkdownError := E.Message;
      end;
    end;
  finally
    Titles.Free;
    PlanIds.Free;
  end;
end;

end.