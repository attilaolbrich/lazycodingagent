unit uWorkflowHandoff;

{$mode ObjFPC}{$H+}

interface

uses
  uRepositoryInterfaces;

function BuildHandoff(const AArtifacts: TWorkflowArtifactRows): string;

implementation

uses
  SysUtils;

function BuildHandoff(const AArtifacts: TWorkflowArtifactRows): string;
var
  I: Integer;
  Block: string;
begin
  Result := '';
  if Length(AArtifacts) = 0 then
    Exit;
  for I := 0 to High(AArtifacts) do begin
    Block := '[handoff stage=' + AArtifacts[I].Stage + ']' + LineEnding +
      AArtifacts[I].Body + LineEnding +
      'trace_id=' + AArtifacts[I].TraceId;
    if Result <> '' then
      Result := Result + LineEnding + LineEnding;
    Result := Result + Block;
  end;
end;

end.