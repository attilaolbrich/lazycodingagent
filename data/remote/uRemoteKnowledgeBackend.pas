unit uRemoteKnowledgeBackend;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, fpjson, uRepositoryInterfaces, uRemoteHttp;

function RemoteKnowledgeSearch(AHttp: IRemoteHttp; const AUrl, ABearer,
  AWorkspaceId, AQuery: string; ATopK: Integer;
  out AHits: TKnowledgeExcerpts; out AError: string): Boolean;

implementation

uses
  jsonparser, Classes;

const
  S_REMOTE_KNOWLEDGE_DOWN = 'remote knowledge unavailable';
  MAX_REMOTE_HITS = 8;

function JsonStringField(AObj: TJSONObject; const AName: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if AObj = nil then
    Exit;
  D := AObj.Find(AName);
  if (D <> nil) and (D.JSONType = jtString) then
    Result := D.AsString;
end;

function JsonNumberField(AObj: TJSONObject; const AName: string; ADefault: Single): Single;
var
  D: TJSONData;
begin
  Result := ADefault;
  if AObj = nil then
    Exit;
  D := AObj.Find(AName);
  if D = nil then
    Exit;
  if D.JSONType = jtNumber then
    Result := Single(D.AsFloat)
  else if D.JSONType = jtString then
    Result := StrToFloatDef(D.AsString, ADefault);
end;

function ParseKnowledgeHits(const AJson: string; AMaxK: Integer;
  out AHits: TKnowledgeExcerpts): Boolean;
var
  Parser: TJSONParser;
  Root, Item: TJSONObject;
  Arr: TJSONArray;
  Data: TJSONData;
  I, N, Limit: Integer;
  Excerpt: TKnowledgeExcerpt;
begin
  Result := False;
  SetLength(AHits, 0);
  if Trim(AJson) = '' then
    Exit;
  try
    Parser := TJSONParser.Create(AJson);
    try
      Data := Parser.Parse;
      if not (Data is TJSONObject) then
        Exit;
      Root := TJSONObject(Data);
      try
        if not (Root.Find('hits') is TJSONArray) then
          Exit(False);
        Arr := TJSONArray(Root.Find('hits'));
        Limit := AMaxK;
        if Limit > MAX_REMOTE_HITS then
          Limit := MAX_REMOTE_HITS;
        if Limit < 1 then
          Limit := MAX_REMOTE_HITS;
        N := 0;
        for I := 0 to Arr.Count - 1 do begin
          if N >= Limit then
            Break;
          if not (Arr.Items[I] is TJSONObject) then
            Continue;
          Item := TJSONObject(Arr.Items[I]);
          FillChar(Excerpt, SizeOf(Excerpt), 0);
          Excerpt.Hit.ChunkId := JsonStringField(Item, 'chunkId');
          Excerpt.Hit.DocumentId := JsonStringField(Item, 'documentId');
          Excerpt.Hit.SourceId := JsonStringField(Item, 'sourceId');
          Excerpt.Hit.Title := JsonStringField(Item, 'title');
          Excerpt.Hit.Loc := JsonStringField(Item, 'loc');
          Excerpt.Hit.Excerpt := JsonStringField(Item, 'excerpt');
          Excerpt.Hit.ContentHash := JsonStringField(Item, 'contentHash');
          Excerpt.Hit.Score := JsonNumberField(Item, 'score', 0);
          Excerpt.Untrusted := True;
          if Trim(Excerpt.Hit.ChunkId) = '' then
            Continue;
          SetLength(AHits, N + 1);
          AHits[N] := Excerpt;
          Inc(N);
        end;
        Result := True;
      finally
        Root.Free;
      end;
    finally
      Parser.Free;
    end;
  except
    Result := False;
  end;
end;

function RemoteKnowledgeSearch(AHttp: IRemoteHttp; const AUrl, ABearer,
  AWorkspaceId, AQuery: string; ATopK: Integer;
  out AHits: TKnowledgeExcerpts; out AError: string): Boolean;
var
  Req: TJSONObject;
  Body, Resp, HttpErr: string;
  K, Status: Integer;
begin
  Result := False;
  AError := '';
  SetLength(AHits, 0);
  if AHttp = nil then begin
    AError := S_REMOTE_KNOWLEDGE_DOWN;
    Exit;
  end;
  K := ATopK;
  if K > MAX_REMOTE_HITS then
    K := MAX_REMOTE_HITS;
  if K < 1 then
    K := MAX_REMOTE_HITS;
  Req := TJSONObject.Create;
  try
    Req.Add('workspaceId', AWorkspaceId);
    Req.Add('query', AQuery);
    Req.Add('k', K);
    Body := Req.AsJSON;
  finally
    Req.Free;
  end;
  if not AHttp.PostJson(AUrl, ABearer, Body, 5000, Resp, HttpErr, Status) then begin
    AError := S_REMOTE_KNOWLEDGE_DOWN;
    Exit;
  end;
  if not ParseKnowledgeHits(Resp, K, AHits) then begin
    AError := S_REMOTE_KNOWLEDGE_DOWN;
    Exit;
  end;
  Result := True;
end;

end.