unit uConfluenceIngest;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uKnowledgeUrlIngest;

type
  TStringArray = array of string;

  TConfluencePage = record
    Id, Title, ParentId, BodyText: string;
  end;

  TConfluenceFetchedPage = record
    Id, Title, Body: string;
  end;

  TConfluencePageArray = array of TConfluenceFetchedPage;

  IConfluenceApi = interface
    ['{B1E456A8-0372-45FF-C4B9-D50618C69AEB}']
    function GetPage(const APageId: string; out APage: TConfluencePage; out AError: string): Boolean;
    function ListChildren(const APageId: string; out AIds: TStringArray; out AError: string): Boolean;
  end;

function FetchConfluencePages(AApi: IConfluenceApi; const ARootId: string;
  out APages: TConfluencePageArray; out AError: string): Boolean;

function CreateConfluenceHttpApi(const ABaseUrl, AToken: string): IConfluenceApi;

implementation

uses
  Classes, fphttpclient, fpjson, jsonparser, opensslsockets;

const
  MAX_CONFLUENCE_PAGES = 50;
  CONFLUENCE_HTTP_TIMEOUT_MS = 15000;

type
  TConfluenceHttpApi = class(TInterfacedObject, IConfluenceApi)
  private
    FBase: string;
    FToken: string;
    function BuildUrl(const APath: string): string;
    function HttpGetJson(const AUrl: string; out AJson: TJSONData; out AError: string): Boolean;
  public
    constructor Create(const ABaseUrl, AToken: string);
    function GetPage(const APageId: string; out APage: TConfluencePage; out AError: string): Boolean;
    function ListChildren(const APageId: string; out AIds: TStringArray; out AError: string): Boolean;
  end;

function CreateConfluenceHttpApi(const ABaseUrl, AToken: string): IConfluenceApi;
begin
  Result := TConfluenceHttpApi.Create(ABaseUrl, AToken);
end;

function TrimTrailingSlash(const S: string): string;
begin
  Result := S;
  while (Length(Result) > 0) and (Result[Length(Result)] = '/') do
    SetLength(Result, Length(Result) - 1);
end;

constructor TConfluenceHttpApi.Create(const ABaseUrl, AToken: string);
begin
  inherited Create;
  FBase := TrimTrailingSlash(Trim(ABaseUrl));
  FToken := AToken;
end;

function TConfluenceHttpApi.BuildUrl(const APath: string): string;
begin
  if Copy(APath, 1, 1) = '/' then
    Result := FBase + APath
  else
    Result := FBase + '/' + APath;
end;

function TConfluenceHttpApi.HttpGetJson(const AUrl: string; out AJson: TJSONData;
  out AError: string): Boolean;
var
  Client: TFPHTTPClient;
  Resp: string;
  Parser: TJSONParser;
begin
  Result := False;
  AJson := nil;
  AError := 'Confluence request failed';
  Client := TFPHTTPClient.Create(nil);
  try
    Client.AllowRedirect := False;
    Client.IOTimeout := CONFLUENCE_HTTP_TIMEOUT_MS;
    Client.ConnectTimeout := CONFLUENCE_HTTP_TIMEOUT_MS;
    Client.AddHeader('Authorization', 'Bearer ' + FToken);
    Client.AddHeader('Accept', 'application/json');
    try
      Resp := Client.Get(AUrl);
    except
      on E: Exception do
      begin
        AError := 'Confluence request failed';
        Exit;
      end;
    end;
    Parser := TJSONParser.Create(Resp);
    try
      AJson := Parser.Parse;
      if AJson = nil then
        Exit;
      Result := True;
      AError := '';
    finally
      Parser.Free;
    end;
  finally
    Client.Free;
  end;
end;

function JsonFieldString(AObj: TJSONObject; const AName: string): string;
var
  N: TJSONData;
begin
  Result := '';
  if AObj = nil then Exit;
  N := AObj.Find(AName);
  if (N <> nil) and (N.JSONType = jtString) then
    Result := N.AsString;
end;

function StorageBodyText(ARoot: TJSONObject): string;
var
  BodyVal, StorageVal: TJSONData;
begin
  Result := '';
  if ARoot = nil then Exit;
  BodyVal := ARoot.Find('body');
  if (BodyVal <> nil) and (BodyVal is TJSONObject) then begin
    StorageVal := TJSONObject(BodyVal).Find('storage');
    if (StorageVal <> nil) and (StorageVal is TJSONObject) then
      Result := JsonFieldString(TJSONObject(StorageVal), 'value');
  end;
end;

function TConfluenceHttpApi.GetPage(const APageId: string; out APage: TConfluencePage;
  out AError: string): Boolean;
var
  Url, Storage, ParentId: string;
  J: TJSONData;
  Root: TJSONObject;
  Anc: TJSONData;
  Ancestors: TJSONArray;
begin
  Result := False;
  FillChar(APage, SizeOf(APage), 0);
  AError := '';
  Url := BuildUrl('/rest/api/content/' + APageId + '?expand=body.storage,ancestors');
  if not HttpGetJson(Url, J, AError) then
    Exit;
  try
    if not (J is TJSONObject) then
    begin
      AError := 'Confluence request failed';
      Exit;
    end;
    Root := TJSONObject(J);
    APage.Id := JsonFieldString(Root, 'id');
    if APage.Id = '' then
      APage.Id := APageId;
    APage.Title := JsonFieldString(Root, 'title');
    ParentId := '';
    Anc := Root.Find('ancestors');
    if (Anc <> nil) and (Anc.JSONType = jtArray) then
    begin
      Ancestors := TJSONArray(Anc);
      if Ancestors.Count > 0 then
      begin
        if TJSONObject(Ancestors.Items[Ancestors.Count - 1]).Find('id') <> nil then
          ParentId := TJSONObject(Ancestors.Items[Ancestors.Count - 1]).Get('id', '');
      end;
    end;
    APage.ParentId := ParentId;
    Storage := StorageBodyText(Root);
    APage.BodyText := StripHtmlToText(Storage);
    Result := True;
  finally
    J.Free;
  end;
end;

function TConfluenceHttpApi.ListChildren(const APageId: string; out AIds: TStringArray;
  out AError: string): Boolean;
var
  Url: string;
  J: TJSONData;
  Root: TJSONObject;
  Arr: TJSONArray;
  I, N: Integer;
  Item: TJSONData;
  Id: string;
begin
  Result := False;
  SetLength(AIds, 0);
  AError := '';
  Url := BuildUrl('/rest/api/content/' + APageId + '/child/page');
  if not HttpGetJson(Url, J, AError) then
    Exit;
  try
    if not (J is TJSONObject) then
    begin
      AError := 'Confluence request failed';
      Exit;
    end;
    Root := TJSONObject(J);
    Arr := TJSONArray(Root.Find('results'));
    if Arr = nil then
    begin
      Result := True;
      Exit;
    end;
    N := 0;
    for I := 0 to Arr.Count - 1 do
    begin
      Item := Arr.Items[I];
      if Item is TJSONObject then
      begin
        Id := JsonFieldString(TJSONObject(Item), 'id');
        if Id <> '' then
        begin
          SetLength(AIds, N + 1);
          AIds[N] := Id;
          Inc(N);
        end;
      end;
    end;
    Result := True;
  finally
    J.Free;
  end;
end;

function ResolveDisplayTitle(const APage: TConfluencePage; ADisplayTitles: TStringList): string;
var
  ParentTitle: string;
begin
  Result := APage.Title;
  if (Trim(APage.ParentId) <> '') and (ADisplayTitles.IndexOfName(APage.ParentId) >= 0) then
  begin
    ParentTitle := ADisplayTitles.Values[APage.ParentId];
    if ParentTitle <> '' then
      Result := ParentTitle + ' / ' + APage.Title;
  end;
end;

function FetchConfluencePages(AApi: IConfluenceApi; const ARootId: string;
  out APages: TConfluencePageArray; out AError: string): Boolean;
type
  TQueueItem = record
    Id: string;
  end;
var
  Queue: array of TQueueItem;
  QHead, QTail: Integer;
  Seen: TStringList;
  DisplayTitles: TStringList;
  Page: TConfluencePage;
  ChildIds: TStringArray;
  I, NPages: Integer;
  CurId: string;
  IsRoot: Boolean;
  OutPage: TConfluenceFetchedPage;
  Err: string;
begin
  Result := False;
  SetLength(APages, 0);
  AError := '';
  if AApi = nil then
  begin
    AError := 'Confluence API not configured';
    Exit;
  end;
  if Trim(ARootId) = '' then
  begin
    AError := 'Invalid page id';
    Exit;
  end;

  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.Duplicates := dupIgnore;
    DisplayTitles := TStringList.Create;
    try
      DisplayTitles.NameValueSeparator := #1;
      DisplayTitles.Duplicates := dupAccept;
      SetLength(Queue, MAX_CONFLUENCE_PAGES * 4);
      QHead := 0;
      QTail := 0;
      Queue[QTail].Id := Trim(ARootId);
      Inc(QTail);
      NPages := 0;

      while QHead < QTail do
      begin
        if NPages >= MAX_CONFLUENCE_PAGES then
          Break;
        CurId := Queue[QHead].Id;
        Inc(QHead);
        if Seen.IndexOf(CurId) >= 0 then
          Continue;
        IsRoot := (Length(APages) = 0) and SameText(CurId, Trim(ARootId));
        if not AApi.GetPage(CurId, Page, Err) then
        begin
          if IsRoot then
          begin
            AError := Err;
            Exit;
          end;
          Continue;
        end;
        Inc(NPages);
        Seen.Add(Page.Id);

        OutPage.Id := Page.Id;
        OutPage.Title := ResolveDisplayTitle(Page, DisplayTitles);
        if OutPage.Title = '' then
          OutPage.Title := Page.Id;
        OutPage.Body := Page.BodyText;
        DisplayTitles.Values[Page.Id] := OutPage.Title;
        SetLength(APages, Length(APages) + 1);
        APages[High(APages)] := OutPage;

        if NPages >= MAX_CONFLUENCE_PAGES then
          Break;

        SetLength(ChildIds, 0);
        if not AApi.ListChildren(Page.Id, ChildIds, Err) then
          Continue;
        for I := 0 to High(ChildIds) do
        begin
          if Seen.IndexOf(ChildIds[I]) >= 0 then
            Continue;
          if QTail >= Length(Queue) then
            Continue;
          Queue[QTail].Id := ChildIds[I];
          Inc(QTail);
        end;
      end;

      Result := Length(APages) > 0;
      if not Result then
        AError := 'No Confluence pages fetched';
    finally
      DisplayTitles.Free;
    end;
  finally
    Seen.Free;
  end;
end;

end.