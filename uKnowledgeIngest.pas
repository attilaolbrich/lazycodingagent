unit uKnowledgeIngest;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uRepositoryInterfaces, uKnowledgeUrlIngest, uUrlSafety, uConfluenceIngest;

function CreateLocalKnowledgeIngest: IKnowledgeIngest;
function CreateLocalKnowledgeIngestWithStore(AStore: IKnowledgeStore): IKnowledgeIngest;
function CreateLocalKnowledgeIngestWithFetcher(AHttp: IHttpGet; AResolve: TResolveProc): IKnowledgeIngest;
function CreateLocalKnowledgeIngestWithConfluence(AApi: IConfluenceApi): IKnowledgeIngest; overload;
function CreateLocalKnowledgeIngestWithConfluence(AApi: IConfluenceApi;
  AResolve: TResolveProc): IKnowledgeIngest; overload;
function CreateKnowledgeIngest: IKnowledgeIngest;

implementation

uses
  Classes, sha1, uAppDatabase, uPdfText, uSecurityManager;

{$IFDEF UNIX}
const
  UNIX_REALPATH_MAX = 4096;

function libc_realpath(path, resolved_path: PAnsiChar): PAnsiChar; cdecl; external 'c' name 'realpath';

function UnixRealPath(const APath: string): string;
var
  Buf: array[0..UNIX_REALPATH_MAX - 1] of AnsiChar;
  InPath: AnsiString;
  P: PAnsiChar;
begin
  InPath := AnsiString(ExpandFileName(APath));
  P := libc_realpath(PAnsiChar(InPath), @Buf[0]);
  if P = nil then
    Result := ExpandFileName(APath)
  else
    Result := string(P);
end;
{$ENDIF}

const
  MAX_INGEST_BYTES = 2 * 1024 * 1024;
  MAX_PDF_INGEST_BYTES = 10 * 1024 * 1024;

var
  GNextJobNonce: QWord = 0;

type
  TLocalKnowledgeIngest = class(TInterfacedObject, IKnowledgeIngest)
  private
    FStore: IKnowledgeStore;
    FInjected: Boolean;
    FHttp: IHttpGet;
    FResolve: TResolveProc;
    FConfluence: IConfluenceApi;
    function GetStore(const AWorkspaceId: string): IKnowledgeStore;
    procedure SetJob(const AStore: IKnowledgeStore; const AJobId, AStatus, AError,
      ASourceId: string; ACancelled: Boolean);
    function ContentHash(const AText: string): string;
    function NewJobId: string;
    function BuildChunks(const AText: string; ADocumentId: string;
      out AChunks: TKnowledgeChunkRows): Integer;
    function NormalizeLocator(const ALocator: string): string;
    function ValidateFileLocator(const ALocator: string): string;
    function ValidatePdfLocator(const ALocator: string): string;
    function ResolveFilePath(const AWorkspaceRoot, ALocator: string;
      out AFullPath: string): Boolean;
{$IFDEF UNIX}
    function RealPathUnderRoot(const AWorkspaceRoot, AFullPath: string): Boolean;
{$ENDIF}
    function LoadFileText(const AWorkspaceRoot, ALocator: string;
      out AText, AErr: string): Boolean;
    function LoadPdfText(const AWorkspaceRoot, ALocator: string;
      out AText, AErr: string): Boolean;
    function LoadTextRequest(const AReq: TIngestRequest; out ASourceId, ADocId, ALoc,
      ATitle, ABody, AErr: string): Boolean;
    function ChunkByIndex(const AChunks: TKnowledgeChunkRows; AIndex: Integer;
      out ARow: TKnowledgeChunkRow): Boolean;
    function JobCancelled(const AStore: IKnowledgeStore; const AJobId: string): Boolean;
    function PersistDocument(const AStore: IKnowledgeStore; const AJobId, ASourceId,
      ADocId, ALoc, ATitle, ABody: string; out AErr: string): Boolean;
  public
    constructor Create; reintroduce;
    constructor CreateWithStore(AStore: IKnowledgeStore);
    constructor CreateWithFetcher(AHttp: IHttpGet; AResolve: TResolveProc);
    constructor CreateWithStoreAndFetcher(AStore: IKnowledgeStore; AHttp: IHttpGet;
      AResolve: TResolveProc);
    constructor CreateWithConfluence(AApi: IConfluenceApi; AResolve: TResolveProc);
    function Start(const AWorkspaceId: string; const AReq: TIngestRequest): string;
    procedure RequestCancel(const AWorkspaceId, AJobId: string);
    function GetJob(const AWorkspaceId, AJobId: string; out AJob: TIngestJobRow): Boolean;
  end;

function CreateLocalKnowledgeIngest: IKnowledgeIngest;
begin
  Result := TLocalKnowledgeIngest.Create;
end;

function CreateLocalKnowledgeIngestWithStore(AStore: IKnowledgeStore): IKnowledgeIngest;
begin
  Result := TLocalKnowledgeIngest.CreateWithStore(AStore);
end;

function CreateLocalKnowledgeIngestWithFetcher(AHttp: IHttpGet; AResolve: TResolveProc): IKnowledgeIngest;
begin
  Result := TLocalKnowledgeIngest.CreateWithFetcher(AHttp, AResolve);
end;

function CreateLocalKnowledgeIngestWithConfluence(AApi: IConfluenceApi): IKnowledgeIngest;
begin
  Result := TLocalKnowledgeIngest.CreateWithConfluence(AApi, DefaultProductionResolve);
end;

function CreateLocalKnowledgeIngestWithConfluence(AApi: IConfluenceApi;
  AResolve: TResolveProc): IKnowledgeIngest;
begin
  Result := TLocalKnowledgeIngest.CreateWithConfluence(AApi, AResolve);
end;

function CreateKnowledgeIngest: IKnowledgeIngest;
begin
  Result := CreateLocalKnowledgeIngest;
end;

constructor TLocalKnowledgeIngest.Create;
begin
  inherited Create;
  FInjected := False;
  FStore := nil;
  FHttp := CreateSafeHttpGet(nil);
  FResolve := DefaultProductionResolve;
  FConfluence := nil;
end;

constructor TLocalKnowledgeIngest.CreateWithStore(AStore: IKnowledgeStore);
begin
  inherited Create;
  FInjected := True;
  FStore := AStore;
  FHttp := CreateSafeHttpGet(nil);
  FResolve := DefaultProductionResolve;
  FConfluence := nil;
end;

constructor TLocalKnowledgeIngest.CreateWithFetcher(AHttp: IHttpGet; AResolve: TResolveProc);
begin
  inherited Create;
  FInjected := False;
  FStore := nil;
  FHttp := AHttp;
  FResolve := AResolve;
  FConfluence := nil;
end;

constructor TLocalKnowledgeIngest.CreateWithStoreAndFetcher(AStore: IKnowledgeStore;
  AHttp: IHttpGet; AResolve: TResolveProc);
begin
  inherited Create;
  FInjected := True;
  FStore := AStore;
  FHttp := AHttp;
  FResolve := AResolve;
  FConfluence := nil;
end;

constructor TLocalKnowledgeIngest.CreateWithConfluence(AApi: IConfluenceApi;
  AResolve: TResolveProc);
begin
  inherited Create;
  FInjected := False;
  FStore := nil;
  FHttp := CreateSafeHttpGet(nil);
  if Assigned(AResolve) then
    FResolve := AResolve
  else
    FResolve := DefaultProductionResolve;
  FConfluence := AApi;
end;

function JsonEscapeForConfig(const S: string): string;
var
  I: Integer;
  C: Char;
begin
  Result := '';
  for I := 1 to Length(S) do begin
    C := S[I];
    case C of
      '\': Result := Result + '\\';
      '"': Result := Result + '\"';
    else
      Result := Result + C;
    end;
  end;
end;

function TLocalKnowledgeIngest.GetStore(const AWorkspaceId: string): IKnowledgeStore;
begin
  if FInjected then begin
    if FStore = nil then
      raise Exception.Create('Injected knowledge store is nil');
    Result := FStore;
  end else begin
    TAppDatabase.OpenWorkspace(AWorkspaceId);
    Result := TAppDatabase.KnowledgeStore(AWorkspaceId);
  end;
end;

function TLocalKnowledgeIngest.ContentHash(const AText: string): string;
var
  D: TSHA1Digest;
begin
  D := SHA1String(UTF8Encode(AText));
  Result := 'sha1:' + LowerCase(string(SHA1Print(D)));
end;

function TLocalKnowledgeIngest.NewJobId: string;
begin
  Inc(GNextJobNonce);
  Result := 'job_' + IntToHex(GetTickCount64, 12) + IntToHex(GNextJobNonce, 8);
end;

procedure TLocalKnowledgeIngest.SetJob(const AStore: IKnowledgeStore; const AJobId,
  AStatus, AError, ASourceId: string; ACancelled: Boolean);
var
  Job: TIngestJobRow;
begin
  if not AStore.GetJob(AJobId, Job) then Exit;
  Job.Status := AStatus;
  Job.ErrorMessage := AError;
  Job.SourceId := ASourceId;
  Job.Cancelled := ACancelled;
  AStore.UpdateJob(Job);
end;

function TLocalKnowledgeIngest.NormalizeLocator(const ALocator: string): string;
begin
  Result := StringReplace(ALocator, '\', '/', [rfReplaceAll]);
end;

function TLocalKnowledgeIngest.ValidateFileLocator(const ALocator: string): string;
var
  Norm, Part: string;
  P: Integer;
begin
  Norm := NormalizeLocator(Trim(ALocator));
  if Norm = '' then
    Exit('Invalid path: (empty)');
  if (Norm[1] = '/') or (Norm[1] = '\') then
    Exit('Invalid path: ' + Norm);
  if (Length(Norm) >= 2) and (Norm[2] = ':') then
    Exit('Invalid path: ' + Norm);
  if Pos('..', Norm) > 0 then
    Exit('Invalid path: ' + Norm);
  Part := Norm;
  while Part <> '' do begin
    P := Pos('/', Part);
    if P = 0 then begin
      if Part = '' then
        Exit('Invalid path: ' + Norm);
      Break;
    end;
    if (P = 1) or (Copy(Part, 1, P - 1) = '') or (Copy(Part, 1, P - 1) = '..') then
      Exit('Invalid path: ' + Norm);
    Delete(Part, 1, P);
  end;
  if not SameText(ExtractFileExt(Norm), '.md') and not SameText(ExtractFileExt(Norm), '.txt') then
    Exit('Invalid path: ' + Norm);
  Result := '';
end;

function TLocalKnowledgeIngest.ValidatePdfLocator(const ALocator: string): string;
var
  Norm, Part: string;
  P: Integer;
begin
  Norm := NormalizeLocator(Trim(ALocator));
  if Norm = '' then
    Exit('Invalid path: (empty)');
  if (Norm[1] = '/') or (Norm[1] = '\') then
    Exit('Invalid path: ' + Norm);
  if (Length(Norm) >= 2) and (Norm[2] = ':') then
    Exit('Invalid path: ' + Norm);
  if Pos('..', Norm) > 0 then
    Exit('Invalid path: ' + Norm);
  Part := Norm;
  while Part <> '' do begin
    P := Pos('/', Part);
    if P = 0 then begin
      if Part = '' then
        Exit('Invalid path: ' + Norm);
      Break;
    end;
    if (P = 1) or (Copy(Part, 1, P - 1) = '') or (Copy(Part, 1, P - 1) = '..') then
      Exit('Invalid path: ' + Norm);
    Delete(Part, 1, P);
  end;
  if not SameText(ExtractFileExt(Norm), '.pdf') then
    Exit('Invalid path: ' + Norm);
  Result := '';
end;

function TLocalKnowledgeIngest.ResolveFilePath(const AWorkspaceRoot, ALocator: string;
  out AFullPath: string): Boolean;
var
  RootNorm, Combined, FullNorm: string;
  Rel: string;
begin
  Result := False;
  AFullPath := '';
  Rel := NormalizeLocator(ALocator);
  RootNorm := IncludeTrailingPathDelimiter(ExpandFileName(AWorkspaceRoot));
  Combined := RootNorm + StringReplace(Rel, '/', PathDelim, [rfReplaceAll]);
  FullNorm := ExpandFileName(Combined);
  if (Length(FullNorm) < Length(RootNorm)) or (Copy(FullNorm, 1, Length(RootNorm)) <> RootNorm) then
    Exit;
{$IFDEF UNIX}
  if not RealPathUnderRoot(AWorkspaceRoot, FullNorm) then
    Exit;
{$ENDIF}
  AFullPath := FullNorm;
  Result := True;
end;

{$IFDEF UNIX}
function TLocalKnowledgeIngest.RealPathUnderRoot(const AWorkspaceRoot,
  AFullPath: string): Boolean;
var
  RootReal, FileReal: string;
begin
  Result := False;
  RootReal := UnixRealPath(ExcludeTrailingPathDelimiter(ExpandFileName(AWorkspaceRoot)));
  if FileExists(AFullPath) then
    FileReal := UnixRealPath(AFullPath)
  else
    FileReal := ExpandFileName(AFullPath);
  if (RootReal = '') or (FileReal = '') then
    Exit(True);
  RootReal := IncludeTrailingPathDelimiter(RootReal);
  FileReal := ExpandFileName(FileReal);
  if (Length(FileReal) < Length(RootReal)) or (Copy(FileReal, 1, Length(RootReal)) <> RootReal) then
    Exit;
  Result := True;
end;
{$ENDIF}

function TLocalKnowledgeIngest.LoadFileText(const AWorkspaceRoot, ALocator: string;
  out AText, AErr: string): Boolean;
var
  FullPath: string;
  FS: TFileStream;
  Sz: Int64;
  Raw: AnsiString;
begin
  Result := False;
  AText := '';
  AErr := ValidateFileLocator(ALocator);
  if AErr <> '' then Exit;
  if not ResolveFilePath(AWorkspaceRoot, ALocator, FullPath) then begin
    AErr := 'Invalid path: ' + NormalizeLocator(ALocator);
    Exit;
  end;
  if not FileExists(FullPath) then begin
    AErr := 'Invalid path: ' + NormalizeLocator(ALocator);
    Exit;
  end;
  FS := TFileStream.Create(FullPath, fmOpenRead or fmShareDenyWrite);
  try
    Sz := FS.Size;
    if Sz > MAX_INGEST_BYTES then begin
      AErr := 'File exceeds 2 MiB: ' + NormalizeLocator(ALocator);
      Exit;
    end;
    SetLength(Raw, Sz);
    if Sz > 0 then
      FS.ReadBuffer(Raw[1], Sz);
    AText := UTF8ToString(Raw);
  finally
    FS.Free;
  end;
  Result := True;
end;

function TLocalKnowledgeIngest.LoadPdfText(const AWorkspaceRoot, ALocator: string;
  out AText, AErr: string): Boolean;
var
  FullPath: string;
  FS: TFileStream;
  Sz: Int64;
begin
  Result := False;
  AText := '';
  AErr := ValidatePdfLocator(ALocator);
  if AErr <> '' then Exit;
  if not ResolveFilePath(AWorkspaceRoot, ALocator, FullPath) then begin
    AErr := 'Invalid path: ' + NormalizeLocator(ALocator);
    Exit;
  end;
  if not FileExists(FullPath) then begin
    AErr := 'Invalid path: ' + NormalizeLocator(ALocator);
    Exit;
  end;
  FS := TFileStream.Create(FullPath, fmOpenRead or fmShareDenyWrite);
  try
    Sz := FS.Size;
    if Sz > MAX_PDF_INGEST_BYTES then begin
      AErr := 'File exceeds 10 MiB: ' + NormalizeLocator(ALocator);
      Exit;
    end;
  finally
    FS.Free;
  end;
  Result := TryExtractPdfText(FullPath, AText, AErr);
end;

function TLocalKnowledgeIngest.LoadTextRequest(const AReq: TIngestRequest;
  out ASourceId, ADocId, ALoc, ATitle, ABody, AErr: string): Boolean;
var
  D: TSHA1Digest;
begin
  Result := False;
  ASourceId := 'text';
  if Length(AReq.Text) > MAX_INGEST_BYTES then begin
    AErr := 'Text exceeds 2 MiB';
    Exit;
  end;
  ABody := AReq.Text;
  D := SHA1String(UTF8Encode(ABody));
  ADocId := 'paste_' + LowerCase(string(SHA1Print(D)));
  ALoc := 'paste:' + ADocId;
  if Trim(AReq.Title) <> '' then
    ATitle := AReq.Title
  else
    ATitle := 'Pasted text';
  Result := True;
end;

function TLocalKnowledgeIngest.BuildChunks(const AText: string; ADocumentId: string;
  out AChunks: TKnowledgeChunkRows): Integer;
var
  Pos0, WinEnd, BreakAt, LowI, I, ChunkIdx, NextPos: Integer;
  ChunkText: string;
  Row: TKnowledgeChunkRow;
begin
  SetLength(AChunks, 0);
  ChunkIdx := 0;
  Pos0 := 0;
  while Pos0 < Length(AText) do begin
    WinEnd := Pos0 + 1200;
    if WinEnd > Length(AText) then
      WinEnd := Length(AText);
    BreakAt := WinEnd;
    LowI := WinEnd - 200;
    if LowI < Pos0 then LowI := Pos0;
    for I := WinEnd - 1 downto LowI do begin
      if AText[I + 1] = #10 then begin
        BreakAt := I + 1;
        Break;
      end;
    end;
    if BreakAt <= Pos0 then
      BreakAt := WinEnd;
    ChunkText := Copy(AText, Pos0 + 1, BreakAt - Pos0);
    Row.Id := ADocumentId + '_' + IntToStr(ChunkIdx);
    Row.DocumentId := ADocumentId;
    Row.ChunkIndex := ChunkIdx;
    Row.Text := ChunkText;
    Row.LocDetail := Format('chars %d-%d', [Pos0, BreakAt]);
    Row.ContentHash := ContentHash(ChunkText);
    SetLength(AChunks, ChunkIdx + 1);
    AChunks[ChunkIdx] := Row;
    Inc(ChunkIdx);
    if BreakAt >= Length(AText) then Break;
    NextPos := BreakAt - 200;
    if NextPos <= Pos0 then
      NextPos := Pos0 + 1;
    Pos0 := NextPos;
  end;
  Result := ChunkIdx;
end;

function TLocalKnowledgeIngest.ChunkByIndex(const AChunks: TKnowledgeChunkRows;
  AIndex: Integer; out ARow: TKnowledgeChunkRow): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(AChunks) do begin
    if AChunks[I].ChunkIndex = AIndex then begin
      ARow := AChunks[I];
      Exit(True);
    end;
  end;
  Result := False;
end;

function TLocalKnowledgeIngest.JobCancelled(const AStore: IKnowledgeStore;
  const AJobId: string): Boolean;
var
  Job: TIngestJobRow;
begin
  Result := AStore.GetJob(AJobId, Job) and (Job.Cancelled or (Job.Status = 'cancelled'));
end;

function TLocalKnowledgeIngest.PersistDocument(const AStore: IKnowledgeStore;
  const AJobId, ASourceId, ADocId, ALoc, ATitle, ABody: string;
  out AErr: string): Boolean;
var
  DocId, DocHash, ExistingDocId, ExistingHash: string;
  NewChunks, OldChunks: TKnowledgeChunkRows;
  I, N: Integer;
  OldRow, NewRow: TKnowledgeChunkRow;
  ChunkId: string;
  Wrote: Boolean;
begin
  Result := False;
  AErr := '';
  DocId := ADocId;
  DocHash := ContentHash(ABody);
  if AStore.FindDocumentByLoc(ASourceId, ALoc, ExistingDocId, ExistingHash) then begin
    if ExistingHash = DocHash then
      Exit(True);
    DocId := ExistingDocId;
  end;

  N := BuildChunks(ABody, DocId, NewChunks);
  AStore.ListChunks(DocId, OldChunks);

  AStore.UpsertDocument(DocId, ASourceId, ATitle, ALoc, DocHash);

  for I := 0 to N - 1 do begin
    if JobCancelled(AStore, AJobId) then begin
      AErr := 'cancelled';
      Exit;
    end;
    NewRow := NewChunks[I];
    Wrote := False;
    if ChunkByIndex(OldChunks, NewRow.ChunkIndex, OldRow) then begin
      if OldRow.ContentHash = NewRow.ContentHash then
        Continue;
      ChunkId := AStore.UpsertChunk(NewRow);
      AStore.DeleteEmbeddingsForChunk(ChunkId);
      Wrote := True;
    end else begin
      AStore.UpsertChunk(NewRow);
      Wrote := True;
    end;
    if Wrote then;
  end;

  for I := 0 to High(OldChunks) do begin
    if OldChunks[I].ChunkIndex >= N then begin
      AStore.DeleteEmbeddingsForChunk(OldChunks[I].Id);
      AStore.DeleteChunk(OldChunks[I].Id);
    end;
  end;
  Result := True;
end;

function TLocalKnowledgeIngest.Start(const AWorkspaceId: string;
  const AReq: TIngestRequest): string;
var
  Store: IKnowledgeStore;
  Job: TIngestJobRow;
  JobId, SourceId, DocId, Loc, Title, Body, ErrMsg: string;
  Pages: TUrlPageArray;
  ConfPages: TConfluencePageArray;
  Depth, I: Integer;
  StartUrl, ConfigJson, Base, PageId, Reason: string;
  Api: IConfluenceApi;
  TokenKey: string;
begin
  Store := GetStore(AWorkspaceId);
  JobId := NewJobId;
  Job.Id := JobId;
  Job.SourceId := '';
  Job.Status := 'queued';
  Job.ErrorMessage := '';
  Job.Cancelled := False;
  Store.InsertJob(Job);
  if Store.GetJob(JobId, Job) and (Job.Cancelled or (Job.Status = 'cancelled')) then begin
    SetJob(Store, JobId, 'cancelled', '', '', True);
    Exit(JobId);
  end;
  SetJob(Store, JobId, 'running', '', '', False);

  SourceId := '';
  DocId := '';
  Loc := '';
  Title := '';
  Body := '';
  ErrMsg := '';

  if AReq.Kind = 'text' then begin
    if not LoadTextRequest(AReq, SourceId, DocId, Loc, Title, Body, ErrMsg) then begin
      SetJob(Store, JobId, 'error', ErrMsg, '', False);
      Exit(JobId);
    end;
  end else if AReq.Kind = 'file' then begin
    Loc := NormalizeLocator(AReq.Locator);
    if not LoadFileText(AReq.WorkspaceRoot, AReq.Locator, Body, ErrMsg) then begin
      SetJob(Store, JobId, 'error', ErrMsg, '', False);
      Exit(JobId);
    end;
    SourceId := 'file:' + Loc;
    DocId := 'doc_' + LowerCase(Copy(ContentHash(Loc), 6, MaxInt));
    if Trim(AReq.Title) <> '' then
      Title := AReq.Title
    else
      Title := Loc;
  end else if AReq.Kind = 'pdf' then begin
    Loc := NormalizeLocator(AReq.Locator);
    if not LoadPdfText(AReq.WorkspaceRoot, AReq.Locator, Body, ErrMsg) then begin
      SetJob(Store, JobId, 'error', ErrMsg, '', False);
      Exit(JobId);
    end;
    SourceId := 'pdf:' + Loc;
    DocId := 'doc_' + LowerCase(Copy(ContentHash(Loc), 6, MaxInt));
    if Trim(AReq.Title) <> '' then
      Title := AReq.Title
    else
      Title := Loc;
  end else if AReq.Kind = 'url' then begin
    StartUrl := Trim(AReq.Locator);
    Depth := AReq.Depth;
    if Depth < 0 then Depth := 0;
    if Depth > 2 then Depth := 2;
    if not FetchUrlPages(FHttp, StartUrl, Depth, FResolve, Pages, ErrMsg) then begin
      SetJob(Store, JobId, 'error', ErrMsg, '', False);
      Exit(JobId);
    end;
    SourceId := 'url_' + LowerCase(Copy(ContentHash(StartUrl), 6, MaxInt));
    ConfigJson := Format('{"depth":%d}', [Depth]);
    try
      Store.BeginWrite;
      try
        Store.UpsertSource(SourceId, 'url', StartUrl, ConfigJson);
        for I := 0 to High(Pages) do begin
          if JobCancelled(Store, JobId) then begin
            Store.RollbackWrite;
            SetJob(Store, JobId, 'cancelled', '', SourceId, True);
            Exit(JobId);
          end;
          Loc := Pages[I].FinalUrl;
          DocId := 'doc_' + LowerCase(Copy(ContentHash(Loc), 6, MaxInt));
          Body := Pages[I].Text;
          if I = 0 then begin
            if Trim(AReq.Title) <> '' then
              Title := AReq.Title
            else
              Title := StartUrl;
          end else
            Title := Loc;
          if not PersistDocument(Store, JobId, SourceId, DocId, Loc, Title, Body, ErrMsg) then begin
            if SameText(ErrMsg, 'cancelled') then begin
              Store.RollbackWrite;
              SetJob(Store, JobId, 'cancelled', '', SourceId, True);
              Exit(JobId);
            end;
            raise Exception.Create(ErrMsg);
          end;
        end;
        Store.CommitWrite;
        SetJob(Store, JobId, 'done', '', SourceId, False);
      except
        on E: Exception do begin
          Store.RollbackWrite;
          SetJob(Store, JobId, 'error', E.Message, '', False);
        end;
      end;
    except
      on E: Exception do
        SetJob(Store, JobId, 'error', E.Message, '', False);
    end;
    Exit(JobId);
  end else if AReq.Kind = 'confluence' then begin
    Base := Trim(AReq.BaseUrl);
    PageId := Trim(AReq.Locator);
    if (Base = '') or (PageId = '') then begin
      SetJob(Store, JobId, 'error', 'Invalid Confluence source', '', False);
      Exit(JobId);
    end;
    if not UrlIsSafe(Base, FResolve, Reason) then begin
      SetJob(Store, JobId, 'error', 'blocked address', '', False);
      Exit(JobId);
    end;
    if FConfluence <> nil then
      Api := FConfluence
    else
      Api := CreateConfluenceHttpApi(Base, AReq.Token);
    if not FetchConfluencePages(Api, PageId, ConfPages, ErrMsg) then begin
      SetJob(Store, JobId, 'error', ErrMsg, '', False);
      Exit(JobId);
    end;
    SourceId := 'conf_' + LowerCase(Copy(ContentHash(Base + #1 + PageId), 6, MaxInt));
    ConfigJson := Format('{"baseUrl":"%s","email":"%s"}',
      [JsonEscapeForConfig(Base), JsonEscapeForConfig(Trim(AReq.Email))]);
  try
      Store.BeginWrite;
      try
        Store.UpsertSource(SourceId, 'confluence', PageId, ConfigJson);
        for I := 0 to High(ConfPages) do begin
          if JobCancelled(Store, JobId) then begin
            Store.RollbackWrite;
            SetJob(Store, JobId, 'cancelled', '', SourceId, True);
            Exit(JobId);
          end;
          Loc := 'confluence:' + ConfPages[I].Id;
          DocId := 'doc_' + LowerCase(Copy(ContentHash(Loc), 6, MaxInt));
          Title := ConfPages[I].Title;
          Body := ConfPages[I].Body;
          if not PersistDocument(Store, JobId, SourceId, DocId, Loc, Title, Body, ErrMsg) then begin
            if SameText(ErrMsg, 'cancelled') then begin
              Store.RollbackWrite;
              SetJob(Store, JobId, 'cancelled', '', SourceId, True);
              Exit(JobId);
            end;
            raise Exception.Create(ErrMsg);
          end;
        end;
        Store.CommitWrite;
        if Trim(AReq.Token) <> '' then begin
          TokenKey := 'confluence.token.' + SourceId;
          TAppDatabase.GlobalSettings.SetString(TokenKey, EncryptSecret(AReq.Token));
        end;
        SetJob(Store, JobId, 'done', '', SourceId, False);
      except
        on E: Exception do begin
          Store.RollbackWrite;
          SetJob(Store, JobId, 'error', E.Message, '', False);
        end;
      end;
    except
      on E: Exception do
        SetJob(Store, JobId, 'error', E.Message, '', False);
    end;
    Exit(JobId);
  end else begin
    SetJob(Store, JobId, 'error', 'Unsupported ingest kind', '', False);
    Exit(JobId);
  end;

  try
    Store.BeginWrite;
    try
      if AReq.Kind = 'file' then
        Store.UpsertSource(SourceId, 'file', Loc, '{}')
      else if AReq.Kind = 'pdf' then
        Store.UpsertSource(SourceId, 'pdf', Loc, '{}')
      else
        Store.UpsertSource(SourceId, 'text', 'text', '{}');
      if not PersistDocument(Store, JobId, SourceId, DocId, Loc, Title, Body, ErrMsg) then begin
        if SameText(ErrMsg, 'cancelled') then begin
          Store.RollbackWrite;
          SetJob(Store, JobId, 'cancelled', '', SourceId, True);
          Exit(JobId);
        end;
        raise Exception.Create(ErrMsg);
      end;
      Store.CommitWrite;
      SetJob(Store, JobId, 'done', '', SourceId, False);
    except
      on E: Exception do begin
        Store.RollbackWrite;
        SetJob(Store, JobId, 'error', E.Message, '', False);
      end;
    end;
  except
    on E: Exception do
      SetJob(Store, JobId, 'error', E.Message, '', False);
  end;
  Result := JobId;
end;

procedure TLocalKnowledgeIngest.RequestCancel(const AWorkspaceId, AJobId: string);
var
  Store: IKnowledgeStore;
  Job: TIngestJobRow;
begin
  Store := GetStore(AWorkspaceId);
  if not Store.GetJob(AJobId, Job) then Exit;
  Job.Cancelled := True;
  Job.Status := 'cancelled';
  Store.UpdateJob(Job);
end;

function TLocalKnowledgeIngest.GetJob(const AWorkspaceId, AJobId: string;
  out AJob: TIngestJobRow): Boolean;
begin
  Result := GetStore(AWorkspaceId).GetJob(AJobId, AJob);
end;

end.