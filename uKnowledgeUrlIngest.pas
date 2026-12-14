unit uKnowledgeUrlIngest;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uUrlSafety;

type
  IHttpGet = interface
    ['{D4E678C0-2594-47BB-A6D1-F72930E81C0D}']
    function Get(const AUrl: string; out ABody, AContentType, AError: string;
      out AStatus: Integer): Boolean;
  end;

  TUrlPage = record
    FinalUrl: string;
    Text: string;
  end;

  TUrlPageArray = array of TUrlPage;

function FetchUrlPages(AHttp: IHttpGet; const AStartUrl: string; ADepth: Integer;
  AResolve: TResolveProc; out APages: TUrlPageArray; out AError: string): Boolean;

function CreateSafeHttpGet(AResolve: TResolveProc): IHttpGet;
function DefaultProductionResolve: TResolveProc;
function StripHtmlToText(const Html: string): string;

implementation

uses
  Classes, StrUtils, uWebFetchUrl, uWebFetchHttp, uWebFetchTypes;

type
  TOsUrlResolver = class
  public
    function Resolve(const AHost: string): string;
  end;

var
  GDefaultOsUrlResolver: TOsUrlResolver;

function DefaultProductionResolve: TResolveProc;
begin
  if GDefaultOsUrlResolver = nil then
    GDefaultOsUrlResolver := TOsUrlResolver.Create;
  Result := @GDefaultOsUrlResolver.Resolve;
end;

function TOsUrlResolver.Resolve(const AHost: string): string;
begin
  Result := OsResolveHostsComma(AHost);
end;

const
  MAX_URL_INGEST_DEPTH = 2;
  MAX_URL_INGEST_PAGES = 20;
  MAX_URL_PAGE_BYTES = 1000000;
  URL_HTTP_TIMEOUT_MS = 15000;
  URL_HTTP_MAX_REDIRECTS = 3;

type
  TUrlQueueItem = record
    Url: string;
    Depth: Integer;
  end;

  TSafeHttpGet = class(TInterfacedObject, IHttpGet)
  private
    FResolve: TResolveProc;
  public
    constructor Create(AResolve: TResolveProc);
    function Get(const AUrl: string; out ABody, AContentType, AError: string;
      out AStatus: Integer): Boolean;
  end;

function CreateSafeHttpGet(AResolve: TResolveProc): IHttpGet;
begin
  Result := TSafeHttpGet.Create(AResolve);
end;

constructor TSafeHttpGet.Create(AResolve: TResolveProc);
begin
  inherited Create;
  if Assigned(AResolve) then
    FResolve := AResolve
  else
    FResolve := DefaultProductionResolve;
end;

function UrlFetchConfig: TWebFetchConfig;
begin
  Result := DefaultWebFetchConfig;
  Result.ConnectTimeoutMs := URL_HTTP_TIMEOUT_MS;
  Result.RequestTimeoutMs := URL_HTTP_TIMEOUT_MS;
  Result.MaxRedirects := URL_HTTP_MAX_REDIRECTS;
  Result.MaxBodyBytes := MAX_URL_PAGE_BYTES;
end;

function TSafeHttpGet.Get(const AUrl: string; out ABody, AContentType, AError: string;
  out AStatus: Integer): Boolean;
var
  Reason, CurrentUrl, ConnectIP, NextUrl: string;
  Parsed: TWebFetchUrl;
  Resp: THttpFetchResponse;
  ErrKind: TWebFetchErrorKind;
  ErrMsg: string;
  Redirects: Integer;
  Config: TWebFetchConfig;
  PinnedUrl: string;
begin
  Result := False;
  ABody := '';
  AContentType := '';
  AError := '';
  AStatus := 0;
  if not UrlIsSafe(AUrl, FResolve, Reason) then
  begin
    AError := 'blocked address';
    Exit;
  end;

  Config := UrlFetchConfig;
  CurrentUrl := Trim(AUrl);
  Redirects := 0;

  while True do
  begin
    if not ParseWebFetchUrl(CurrentUrl, Parsed, ErrKind, ErrMsg) then
    begin
      AError := ErrMsg;
      Exit;
    end;

    if not UrlIsSafe(CurrentUrl, FResolve, Reason) then
    begin
      AError := 'blocked address';
      Exit;
    end;

    if not SelectConnectAddress(Parsed, ConnectIP, ErrKind, ErrMsg) then
    begin
      if ErrKind = wfekBlockedDestination then
        AError := 'blocked address'
      else
        AError := ErrMsg;
      Exit;
    end;

    PinnedUrl := BuildPinnedRequestUrl(Parsed, ConnectIP);
    if not HttpFetchUrl(PinnedUrl, Parsed, ConnectIP, Parsed.Host, Config, nil,
      Resp, ErrKind, ErrMsg) then
    begin
      if ErrKind = wfekBlockedDestination then
        AError := 'blocked address'
      else if ErrKind = wfekContentTooLarge then
        AError := 'page exceeds 1000000 bytes'
      else if ErrKind = wfekTimeout then
        AError := 'Request timed out'
      else
        AError := ErrMsg;
      Exit;
    end;

    AStatus := Resp.StatusCode;
    if (Resp.StatusCode >= 300) and (Resp.StatusCode < 400) then
    begin
      Inc(Redirects);
      if Redirects > URL_HTTP_MAX_REDIRECTS then
      begin
        AError := 'Too many redirects';
        Exit;
      end;
      if not ResolveRedirectUrl(CurrentUrl, Resp.Location, NextUrl, ErrKind, ErrMsg) then
      begin
        AError := ErrMsg;
        Exit;
      end;
      if not UrlIsSafe(NextUrl, FResolve, Reason) then
      begin
        AError := 'blocked address';
        Exit;
      end;
      CurrentUrl := NextUrl;
      Continue;
    end;

    if (Resp.StatusCode < 200) or (Resp.StatusCode >= 300) then
    begin
      AError := Format('HTTP %d', [Resp.StatusCode]);
      Exit;
    end;

    if Length(Resp.Body) > MAX_URL_PAGE_BYTES then
    begin
      AError := 'page exceeds 1000000 bytes';
      Exit;
    end;

    ABody := string(Resp.Body);
    AContentType := Resp.ContentType;
    Result := True;
    Exit;
  end;
end;

function LowerStr(const S: string): string;
begin
  Result := LowerCase(S);
end;

procedure RemoveTaggedBlocks(var Html: string; const TagName: string);
var
  L, OpenTag, CloseTag: string;
  POpen, PClose, ContentStart, StartPos, EndPos: Integer;
begin
  L := LowerStr(Html);
  OpenTag := '<' + LowerCase(TagName);
  CloseTag := '</' + LowerCase(TagName) + '>';
  POpen := Pos(OpenTag, L);
  while POpen > 0 do
  begin
    ContentStart := POpen + Length(OpenTag);
    while (ContentStart <= Length(Html)) and (Html[ContentStart] <> '>') do
      Inc(ContentStart);
    if ContentStart > Length(Html) then
      Break;
    PClose := Pos(CloseTag, L, ContentStart);
    if PClose = 0 then
      Break;
    StartPos := POpen;
    EndPos := PClose + Length(CloseTag) - 1;
    Delete(Html, StartPos, EndPos - StartPos + 1);
    L := LowerStr(Html);
    POpen := Pos(OpenTag, L);
  end;
end;

function HtmlEntityDecode(const S: string): string;
begin
  Result := S;
  Result := StringReplace(Result, '&amp;', '&', [rfReplaceAll]);
  Result := StringReplace(Result, '&lt;', '<', [rfReplaceAll]);
  Result := StringReplace(Result, '&gt;', '>', [rfReplaceAll]);
  Result := StringReplace(Result, '&quot;', '"', [rfReplaceAll]);
  Result := StringReplace(Result, '&nbsp;', ' ', [rfReplaceAll]);
end;

function StripHtmlToText(const Html: string): string;
var
  I: Integer;
  InTag: Boolean;
  Ch: Char;
  Buf, Work: string;
begin
  Work := Html;
  RemoveTaggedBlocks(Work, 'script');
  RemoveTaggedBlocks(Work, 'style');
  InTag := False;
  Buf := '';
  for I := 1 to Length(Work) do
  begin
    Ch := Work[I];
    if Ch = '<' then
      InTag := True
    else if Ch = '>' then
      InTag := False
    else if not InTag then
      Buf := Buf + Ch;
  end;
  Result := HtmlEntityDecode(Buf);
  Result := Trim(StringReplace(Result, #13, ' ', [rfReplaceAll]));
  Result := Trim(StringReplace(Result, #10, ' ', [rfReplaceAll]));
  while Pos('  ', Result) > 0 do
    Result := StringReplace(Result, '  ', ' ', [rfReplaceAll]);
  Result := Trim(Result);
end;

function ResolvePageLink(const BaseUrl, Href: string): string;
var
  L, Loc, BaseParsed: TWebFetchUrl;
  ErrKind: TWebFetchErrorKind;
  ErrMsg, Link, BaseTrim: string;
  Slash: SizeInt;
begin
  Result := '';
  Link := Trim(Href);
  if Link = '' then
    Exit;
  if Link[1] = '#' then
    Exit;

  if (Pos('http://', LowerCase(Link)) = 1) or (Pos('https://', LowerCase(Link)) = 1) then
  begin
    if not ParseWebFetchUrl(Link, Loc, ErrKind, ErrMsg) then
      Exit;
    Result := Loc.OriginalUrl;
    Exit;
  end;

  if SameText(Copy(Link, 1, 11), 'javascript:') then
    Exit;
  if SameText(Copy(Link, 1, 5), 'file:') then
    Exit;

  if not ParseWebFetchUrl(BaseUrl, BaseParsed, ErrKind, ErrMsg) then
    Exit;

  if Link[1] = '/' then
  begin
    Result := BaseParsed.Scheme + '://' + BaseParsed.Host;
    if ((BaseParsed.Port <> 80) and (not BaseParsed.Secure)) or
       (BaseParsed.Secure and (BaseParsed.Port <> 443)) then
      Result := Result + ':' + IntToStr(BaseParsed.Port);
    Result := Result + Link;
  end
  else
  begin
    BaseTrim := BaseUrl;
    Slash := Length(BaseTrim);
    while (Slash > 0) and (BaseTrim[Slash] <> '/') do
      Dec(Slash);
    if Slash = 0 then
      Result := BaseParsed.Scheme + '://' + BaseParsed.Host + '/' + Link
    else
      Result := Copy(BaseTrim, 1, Slash) + Link;
  end;

  if not ParseWebFetchUrl(Result, Loc, ErrKind, ErrMsg) then
    Result := '';
end;

procedure CollectHrefLinks(const Html: string; AOut: TStringList);
var
  L: string;
  P, I, StartVal: Integer;
  Quote: Char;
begin
  L := LowerStr(Html);
  P := 1;
  while P <= Length(L) do
  begin
    P := PosEx('href', L, P);
    if P = 0 then
      Break;
    I := P + 4;
    while (I <= Length(L)) and (L[I] in [' ', #9, #13, #10]) do
      Inc(I);
    if (I > Length(L)) or (L[I] <> '=') then
    begin
      Inc(P);
      Continue;
    end;
    Inc(I);
    while (I <= Length(L)) and (L[I] in [' ', #9, #13, #10]) do
      Inc(I);
    if I > Length(Html) then
      Break;
    Quote := Html[I];
    if (Quote <> '"') and (Quote <> '''') then
    begin
      Inc(P);
      Continue;
    end;
    Inc(I);
    StartVal := I;
    while (I <= Length(Html)) and (Html[I] <> Quote) do
      Inc(I);
    if I > Length(Html) then
      Break;
    AOut.Add(Copy(Html, StartVal, I - StartVal));
    P := I;
  end;
end;

function ClampDepth(ADepth: Integer): Integer;
begin
  if ADepth < 0 then
    Result := 0
  else if ADepth > MAX_URL_INGEST_DEPTH then
    Result := MAX_URL_INGEST_DEPTH
  else
    Result := ADepth;
end;

function FetchUrlPages(AHttp: IHttpGet; const AStartUrl: string; ADepth: Integer;
  AResolve: TResolveProc; out APages: TUrlPageArray; out AError: string): Boolean;
var
  DepthLimit: Integer;
  Queue: array of TUrlQueueItem;
  QHead, QTail: Integer;
  Seen: TStringList;
  Hrefs: TStringList;
  Reason, Body, ContentType, Err, Resolved, FetchUrl, ReasonSafe: string;
  Status: Integer;
  Page: TUrlPage;
  IsStart: Boolean;
  Item: TUrlQueueItem;
  I: Integer;
begin
  Result := False;
  SetLength(APages, 0);
  AError := '';
  if AHttp = nil then
  begin
    AError := 'HTTP fetcher not configured';
    Exit;
  end;

  DepthLimit := ClampDepth(ADepth);
  if not UrlIsSafe(AStartUrl, AResolve, Reason) then
  begin
    AError := 'blocked address';
    Exit;
  end;

  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.Duplicates := dupIgnore;
    Hrefs := TStringList.Create;
    try
      SetLength(Queue, MAX_URL_INGEST_PAGES * 2);
      QHead := 0;
      QTail := 0;
      Queue[QTail].Url := Trim(AStartUrl);
      Queue[QTail].Depth := 0;
      Inc(QTail);

      while (QHead < QTail) and (Length(APages) < MAX_URL_INGEST_PAGES) do
      begin
        Item := Queue[QHead];
        Inc(QHead);
        FetchUrl := Item.Url;
        IsStart := SameText(FetchUrl, Trim(AStartUrl));

        if Seen.IndexOf(FetchUrl) >= 0 then
          Continue;
        Seen.Add(FetchUrl);

        if not UrlIsSafe(FetchUrl, AResolve, ReasonSafe) then
        begin
          if IsStart then
          begin
            AError := 'blocked address';
            Exit;
          end;
          Continue;
        end;

        if not AHttp.Get(FetchUrl, Body, ContentType, Err, Status) then
        begin
          if IsStart then
          begin
            AError := Err;
            Exit;
          end;
          Continue;
        end;

        if Length(Body) > MAX_URL_PAGE_BYTES then
        begin
          if IsStart then
          begin
            AError := 'page exceeds 1000000 bytes';
            Exit;
          end;
          Continue;
        end;

        Page.FinalUrl := FetchUrl;
        Page.Text := StripHtmlToText(Body);
        SetLength(APages, Length(APages) + 1);
        APages[High(APages)] := Page;

        if Item.Depth >= DepthLimit then
          Continue;

        Hrefs.Clear;
        CollectHrefLinks(Body, Hrefs);
        for I := 0 to Hrefs.Count - 1 do
        begin
          Resolved := ResolvePageLink(FetchUrl, Hrefs[I]);
          if Resolved = '' then
            Continue;
          if Seen.IndexOf(Resolved) >= 0 then
            Continue;
          if (QTail >= Length(Queue)) or (Seen.Count + (QTail - QHead) >= MAX_URL_INGEST_PAGES * 4) then
            Continue;
          if not UrlIsSafe(Resolved, AResolve, ReasonSafe) then
            Continue;
          Queue[QTail].Url := Resolved;
          Queue[QTail].Depth := Item.Depth + 1;
          Inc(QTail);
        end;
      end;

      Result := Length(APages) > 0;
      if not Result then
        AError := 'No pages fetched';
    finally
      Hrefs.Free;
    end;
  finally
    Seen.Free;
  end;
end;

end.