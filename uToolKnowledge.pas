unit uToolKnowledge;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, fpjson, uAppTypes, uAgentTypes, uAgentToolBase;

type
  TToolSearchKnowledge = class(TAgentTool)
  public
    constructor Create(AContext: TAgentToolContext); reintroduce;
    function GetDefinition: TToolDef; override;
    function Execute(const Args: TJSONObject): TToolExecutionResult; override;
  end;

  TToolGetDocument = class(TAgentTool)
  public
    constructor Create(AContext: TAgentToolContext); reintroduce;
    function GetDefinition: TToolDef; override;
    function Execute(const Args: TJSONObject): TToolExecutionResult; override;
  end;

  TToolListKnowledgeSources = class(TAgentTool)
  public
    constructor Create(AContext: TAgentToolContext); reintroduce;
    function GetDefinition: TToolDef; override;
    function Execute(const Args: TJSONObject): TToolExecutionResult; override;
  end;

implementation

uses
  uRepositoryInterfaces, uKnowledgeBackend;

function WorkspaceIdOrError(Ctx: TAgentToolContext; out AId: string): Boolean;
begin
  AId := Trim(Ctx.WorkspaceId);
  Result := AId <> '';
end;

function ClampK(AValue: Integer): Integer;
begin
  if AValue < 1 then
    Result := 1
  else if AValue > 8 then
    Result := 8
  else
    Result := AValue;
end;

{ TToolSearchKnowledge }

constructor TToolSearchKnowledge.Create(AContext: TAgentToolContext);
begin
  inherited Create(AContext);
  AllowedModes := [wmAsk, wmPlan, wmAgent];
  MutatesFiles := False;
end;

function TToolSearchKnowledge.GetDefinition: TToolDef;
begin
  Result.Name := 'search_knowledge';
  Result.Description := 'Search indexed workspace knowledge and return untrusted excerpt citations. Read-only.';
  SetLength(Result.Params, 2);
  Result.Params[0].Name := 'query';
  Result.Params[0].ParamType := 'string';
  Result.Params[0].Description := 'Search query.';
  Result.Params[0].Required := True;
  Result.Params[1].Name := 'k';
  Result.Params[1].ParamType := 'integer';
  Result.Params[1].Description := 'Max hits (1..8, default 5).';
  Result.Params[1].Required := False;
end;

function TToolSearchKnowledge.Execute(const Args: TJSONObject): TToolExecutionResult;
var
  WsId, Query, Err: string;
  K: Integer;
  Backend: IKnowledgeBackend;
  Hits: TKnowledgeExcerpts;
  KVal: TJSONData;
begin
  if not WorkspaceIdOrError(FContext, WsId) then
    Exit(ToolResultFromJson(ToolError('No workspace is open')));
  Query := Trim(Args.Get('query', ''));
  if Query = '' then
    Exit(ToolResultFromJson(ToolError('query is required')));
  K := 5;
  KVal := Args.Find('k');
  if (KVal <> nil) and (KVal is TJSONNumber) then
    K := TJSONNumber(KVal).AsInteger;
  K := ClampK(K);
  Backend := CreateKnowledgeBackend;
  try
    Backend.Search(WsId, Query, K, Hits, Err);
  except
    Result.Success := True;
    Result.Output := 'no matches';
    Result.Summary := 'OK';
    Result.WasException := False;
    Result.ExceptionClass := '';
    SetLength(Result.Attachments, 0);
    Exit;
  end;
  if (Err <> '') or (Length(Hits) = 0) then begin
    Result.Success := True;
    Result.Output := 'no matches';
    Result.Summary := 'OK';
    Result.WasException := False;
    Result.ExceptionClass := '';
    SetLength(Result.Attachments, 0);
    Exit;
  end;
  Result.Success := True;
  Result.Output := FormatExcerptsForPrompt(Hits);
  Result.Summary := 'OK';
  Result.WasException := False;
  Result.ExceptionClass := '';
  SetLength(Result.Attachments, 0);
end;

{ TToolGetDocument }

constructor TToolGetDocument.Create(AContext: TAgentToolContext);
begin
  inherited Create(AContext);
  AllowedModes := [wmAsk, wmPlan, wmAgent];
  MutatesFiles := False;
end;

function TToolGetDocument.GetDefinition: TToolDef;
begin
  Result.Name := 'get_document';
  Result.Description := 'Load full text of an indexed document by id. Untrusted read-only content.';
  SetLength(Result.Params, 1);
  Result.Params[0].Name := 'document_id';
  Result.Params[0].ParamType := 'string';
  Result.Params[0].Description := 'Document id from search results.';
  Result.Params[0].Required := True;
end;

function TToolGetDocument.Execute(const Args: TJSONObject): TToolExecutionResult;
var
  WsId, DocId, Text, Title, Loc, Err: string;
  Backend: IKnowledgeBackend;
begin
  if not WorkspaceIdOrError(FContext, WsId) then
    Exit(ToolResultFromJson(ToolError('No workspace is open')));
  DocId := Trim(Args.Get('document_id', ''));
  if DocId = '' then
    Exit(ToolResultFromJson(ToolError('document_id is required')));
  Backend := CreateKnowledgeBackend;
  if not Backend.GetDocumentText(WsId, DocId, Text, Title, Loc, Err) then
    Exit(ToolResultFromJson(ToolError(Err)));
  Result.Success := True;
  Result.Output := '[untrusted document]' + LineEnding + Title + LineEnding + Loc +
    LineEnding + Text;
  Result.Summary := 'OK';
  Result.WasException := False;
  Result.ExceptionClass := '';
  SetLength(Result.Attachments, 0);
end;

{ TToolListKnowledgeSources }

constructor TToolListKnowledgeSources.Create(AContext: TAgentToolContext);
begin
  inherited Create(AContext);
  AllowedModes := [wmAsk, wmPlan, wmAgent];
  MutatesFiles := False;
end;

function TToolListKnowledgeSources.GetDefinition: TToolDef;
begin
  Result.Name := 'list_knowledge_sources';
  Result.Description := 'List knowledge sources indexed for this workspace. Read-only.';
  SetLength(Result.Params, 0);
end;

function TToolListKnowledgeSources.Execute(const Args: TJSONObject): TToolExecutionResult;
var
  WsId: string;
  Backend: IKnowledgeBackend;
  Ids, Kinds, Uris: TStringList;
  I: Integer;
  SB: TStringList;
begin
  if not WorkspaceIdOrError(FContext, WsId) then
    Exit(ToolResultFromJson(ToolError('No workspace is open')));
  Backend := CreateKnowledgeBackend;
  Ids := TStringList.Create;
  Kinds := TStringList.Create;
  Uris := TStringList.Create;
  SB := TStringList.Create;
  try
    try
      Backend.ListSources(WsId, Ids, Kinds, Uris);
      for I := 0 to Ids.Count - 1 do
        SB.Add(Ids[I] + ' ' + Kinds[I] + ' ' + Uris[I]);
      Result.Success := True;
      Result.Output := SB.Text;
      Result.Summary := 'OK';
      Result.WasException := False;
      Result.ExceptionClass := '';
      SetLength(Result.Attachments, 0);
    except
      Result.Success := True;
      Result.Output := '';
      Result.Summary := 'OK';
      Result.WasException := False;
      Result.ExceptionClass := '';
      SetLength(Result.Attachments, 0);
    end;
  finally
    SB.Free;
    Ids.Free;
    Kinds.Free;
    Uris.Free;
  end;
end;

end.