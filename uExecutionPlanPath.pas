unit uExecutionPlanPath;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

procedure ValidateExecutionPlanMarkdownDir(const ARelativeDir: string);
procedure ValidateExecutionPlanPathUnderWorkspace(const AWorkspaceRoot,
  ARelativeDir: string);

function ResolveExecutionPlanDir(const AWorkspaceRoot, ARelativeDir: string): string;

implementation

const
  PLAN_PREFIX = '.plan/execution/';

function PlanIdSegmentValid(const S: string): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := S <> '';
  if not Result then Exit;
  for I := 1 to Length(S) do begin
    C := S[I];
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then
      Exit(False);
  end;
  Result := True;
end;

procedure ValidateExecutionPlanMarkdownDir(const ARelativeDir: string);
var
  Rest: string;
begin
  if ARelativeDir = '' then
    raise Exception.Create('Invalid execution plan directory');
  if (ARelativeDir[1] = '/') or (ARelativeDir[1] = '\') then
    raise Exception.Create('Invalid execution plan directory');
  if (Length(ARelativeDir) >= 2) and (ARelativeDir[2] = ':') then
    raise Exception.Create('Invalid execution plan directory');
  if Pos('..', ARelativeDir) > 0 then
    raise Exception.Create('Invalid execution plan directory');
  if Length(ARelativeDir) < Length(PLAN_PREFIX) then
    raise Exception.Create('Invalid execution plan directory');
  if Copy(ARelativeDir, 1, Length(PLAN_PREFIX)) <> PLAN_PREFIX then
    raise Exception.Create('Invalid execution plan directory');
  Rest := Copy(ARelativeDir, Length(PLAN_PREFIX) + 1, MaxInt);
  if (Rest = '') or (Pos('/', Rest) > 0) or (Pos('\', Rest) > 0) then
    raise Exception.Create('Invalid execution plan directory');
  if not PlanIdSegmentValid(Rest) then
    raise Exception.Create('Invalid execution plan directory');
end;

function ResolveExecutionPlanDir(const AWorkspaceRoot, ARelativeDir: string): string;
var
  Combined: string;
begin
  Combined := IncludeTrailingPathDelimiter(ExpandFileName(AWorkspaceRoot)) +
    StringReplace(ARelativeDir, '/', PathDelim, [rfReplaceAll]);
  Result := ExpandFileName(Combined);
end;

procedure ValidateExecutionPlanPathUnderWorkspace(const AWorkspaceRoot,
  ARelativeDir: string);
var
  RootNorm, FullNorm: string;
begin
  ValidateExecutionPlanMarkdownDir(ARelativeDir);
  if Trim(AWorkspaceRoot) = '' then
    raise Exception.Create('Invalid execution plan directory');
  RootNorm := IncludeTrailingPathDelimiter(ExpandFileName(AWorkspaceRoot));
  FullNorm := ResolveExecutionPlanDir(AWorkspaceRoot, ARelativeDir);
  if (Length(FullNorm) < Length(RootNorm)) or
     (Copy(FullNorm, 1, Length(RootNorm)) <> RootNorm) then
    raise Exception.Create('Invalid execution plan directory');
end;

end.