unit uExecutionPlanMarkdown;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, Classes, uRepositoryInterfaces;

procedure WriteExecutionPlanProgress(const AWorkspaceRoot, ARelativeDir: string;
  const ATasks: TExecutionTaskRows);

implementation

uses
  uExecutionPlanPath;

procedure SaveUtf8TextFile(const APath: string; const AContent: string);
var
  FS: TFileStream;
  Utf8: UTF8String;
begin
  Utf8 := UTF8Encode(AContent);
  FS := TFileStream.Create(APath, fmCreate);
  try
    if Length(Utf8) > 0 then
      FS.WriteBuffer(PAnsiChar(Utf8)^, Length(Utf8));
  finally
    FS.Free;
  end;
end;

function SanitizeTitleForLine(const ATitle: string): string;
begin
  Result := StringReplace(ATitle, '/', ' ', [rfReplaceAll]);
  Result := StringReplace(Result, '\', ' ', [rfReplaceAll]);
end;

procedure WriteExecutionPlanProgress(const AWorkspaceRoot, ARelativeDir: string;
  const ATasks: TExecutionTaskRows);
var
  Dir, FilePath: string;
  SL: TStringList;
  I: Integer;
  Mark: string;
begin
  ValidateExecutionPlanPathUnderWorkspace(AWorkspaceRoot, ARelativeDir);
  Dir := ResolveExecutionPlanDir(AWorkspaceRoot, ARelativeDir);
  if not ForceDirectories(Dir) then
    raise Exception.Create('Could not create execution plan directory');
  FilePath := IncludeTrailingPathDelimiter(Dir) + 'progress.md';
  SL := TStringList.Create;
  try
    for I := 0 to High(ATasks) do begin
      if ATasks[I].Status = 'completed' then
        Mark := '[x]'
      else
        Mark := '[ ]';
      SL.Add(Format('- %s %s %s', [Mark, ATasks[I].TaskId,
        SanitizeTitleForLine(ATasks[I].Title)]));
    end;
    SaveUtf8TextFile(FilePath, SL.Text);
  finally
    SL.Free;
  end;
end;

end.