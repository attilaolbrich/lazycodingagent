program test_pdf_ingest;

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, uAppDatabase, uRepositoryInterfaces, uKnowledgeIngest, uPdfText;

function TempDataRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-pdfdb-' +
    IntToStr(GetProcessID);
end;

function TempWorkspaceRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'lca-pdfws-' +
    IntToStr(GetProcessID);
  ForceDirectories(Result);
end;

procedure Fail(const Msg: string);
begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
end;

function HelloPdfBody: AnsiString;
begin
  Result := '%PDF-1.1' + #10 +
    '1 0 obj' + #10 +
    '<< /Length 68 >>' + #10 +
    'stream' + #10 +
    'BT /F1 12 Tf (PdfHelloToken text layer) Tj ET' + #10 +
    'endstream' + #10 +
    'endobj' + #10 +
    '%%EOF';
end;

function ShortTextPdfBody: AnsiString;
begin
  Result := '%PDF-1.1' + #10 +
    'stream' + #10 +
    '(Hi) Tj' + #10 +
    'endstream' + #10 +
    '%%EOF';
end;

procedure SaveAnsiFile(const APath: string; const AContent: AnsiString);
var
  FS: TFileStream;
begin
  ForceDirectories(ExtractFilePath(APath));
  FS := TFileStream.Create(APath, fmCreate);
  try
    if Length(AContent) > 0 then
      FS.WriteBuffer(AContent[1], Length(AContent));
  finally
    FS.Free;
  end;
end;

procedure TestExtractorHello;
var
  Path, Text, Err: string;
begin
  Path := IncludeTrailingPathDelimiter(TempWorkspaceRoot) + 'notes' + PathDelim +
    'hello.pdf';
  SaveAnsiFile(Path, HelloPdfBody);
  if not TryExtractPdfText(Path, Text, Err) then
    Fail('Hello PDF extract failed: ' + Err);
  if Pos('PdfHelloToken', Text) = 0 then
    Fail('Hello PDF missing PdfHelloToken');
end;

function ChunkContainsToken(const Store: IKnowledgeStore; const ASourceId,
  AToken: string): Boolean;
var
  DocIds, Titles, Locs: TStringList;
  J: Integer;
  Chunks: TKnowledgeChunkRows;
begin
  Result := False;
  DocIds := TStringList.Create;
  Titles := TStringList.Create;
  Locs := TStringList.Create;
  try
    Store.ListDocuments(ASourceId, DocIds, Titles, Locs);
    for J := 0 to DocIds.Count - 1 do begin
      Store.ListChunks(DocIds[J], Chunks);
      if (Length(Chunks) > 0) and (Pos(AToken, Chunks[0].Text) > 0) then
        Exit(True);
    end;
  finally
    DocIds.Free;
    Titles.Free;
    Locs.Free;
  end;
end;

function SourceKindIsPdf(const Store: IKnowledgeStore; const ALoc: string): Boolean;
var
  Ids, Kinds, Uris: TStringList;
  I: Integer;
begin
  Result := False;
  Ids := TStringList.Create;
  Kinds := TStringList.Create;
  Uris := TStringList.Create;
  try
    Store.ListSources(Ids, Kinds, Uris);
    for I := 0 to Ids.Count - 1 do begin
      if SameText(Kinds[I], 'pdf') and SameText(Uris[I], ALoc) then
        Exit(True);
    end;
  finally
    Ids.Free;
    Kinds.Free;
    Uris.Free;
  end;
end;

procedure TestIngestHello;
const
  WsId = 'test-ws-pdf';
var
  WsRoot, Path, Loc, SourceId: string;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Loc := 'notes/hello.pdf';
  Path := IncludeTrailingPathDelimiter(WsRoot) + StringReplace(Loc, '/', PathDelim,
    [rfReplaceAll]);
  SaveAnsiFile(Path, HelloPdfBody);
  SourceId := 'pdf:' + Loc;

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'pdf';
    Req.Locator := Loc;
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'done') then
      Fail('PDF ingest expected done, got ' + Job.Status + ' err=' + Job.ErrorMessage);
    Store := TAppDatabase.KnowledgeStore(WsId);
    if not ChunkContainsToken(Store, SourceId, 'PdfHelloToken') then
      Fail('Chunk should contain PdfHelloToken');
    if not SourceKindIsPdf(Store, Loc) then
      Fail('Source kind should be pdf');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestNotPdfFile;
const
  WsId = 'test-ws-notpdf';
var
  WsRoot, Path, Loc: string;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  DocId, Hash: string;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Loc := 'notes/notpdf.pdf';
  Path := IncludeTrailingPathDelimiter(WsRoot) + StringReplace(Loc, '/', PathDelim,
    [rfReplaceAll]);
  SaveAnsiFile(Path, AnsiString('this is plain text not a pdf document'));

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'pdf';
    Req.Locator := Loc;
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'error') then
      Fail('Fake PDF expected error status');
    if Job.ErrorMessage <> 'Unsupported PDF' then
      Fail('Fake PDF expected Unsupported PDF, got ' + Job.ErrorMessage);
    Store := TAppDatabase.KnowledgeStore(WsId);
    if Store.FindDocumentByLoc('pdf:' + Loc, Loc, DocId, Hash) then
      Fail('Fake PDF should not create document');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestShortTextLayer;
const
  WsId = 'test-ws-shortpdf';
var
  WsRoot, Path, Loc, Text, Err: string;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
  Store: IKnowledgeStore;
  DocId, Hash: string;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  Loc := 'notes/short.pdf';
  Path := IncludeTrailingPathDelimiter(WsRoot) + StringReplace(Loc, '/', PathDelim,
    [rfReplaceAll]);
  SaveAnsiFile(Path, ShortTextPdfBody);
  if TryExtractPdfText(Path, Text, Err) then
    Fail('Short PDF extract should fail');
  if Err <> 'No text layer in PDF' then
    Fail('Short PDF expected No text layer in PDF, got ' + Err);

  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'pdf';
    Req.Locator := Loc;
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'error') then
      Fail('Short PDF ingest expected error');
    if Job.ErrorMessage <> 'No text layer in PDF' then
      Fail('Short PDF ingest message mismatch');
    Store := TAppDatabase.KnowledgeStore(WsId);
    if Store.FindDocumentByLoc('pdf:' + Loc, Loc, DocId, Hash) then
      Fail('Short PDF should not create document');
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestPathEscape;
const
  WsId = 'test-ws-pdfpath';
var
  WsRoot: string;
  Ingest: IKnowledgeIngest;
  Req: TIngestRequest;
  JobId: string;
  Job: TIngestJobRow;
begin
  WsRoot := TempWorkspaceRoot;
  TAppDatabase.SetConfigRootOverride(TempDataRoot);
  TAppDatabase.OpenWorkspace(WsId);
  try
    Ingest := CreateLocalKnowledgeIngest;
    FillChar(Req, SizeOf(Req), 0);
    Req.WorkspaceRoot := WsRoot;
    Req.Kind := 'pdf';
    Req.Locator := '../x.pdf';
    JobId := Ingest.Start(WsId, Req);
    if not Ingest.GetJob(WsId, JobId, Job) or not SameText(Job.Status, 'error') then
      Fail('Path escape expected error');
    if Copy(Job.ErrorMessage, 1, 13) <> 'Invalid path:' then
      Fail('Path escape expected Invalid path prefix, got ' + Job.ErrorMessage);
  finally
    TAppDatabase.CloseWorkspace(WsId);
  end;
end;

procedure TestPdfUnitHygiene;
var
  Path, Src: string;
  SL: TStringList;
  L: string;
begin
  Path := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../uPdfText.pas');
  if not FileExists(Path) then
    Fail('uPdfText.pas not found at ' + Path);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    L := LowerCase(SL.Text);
    if Pos('tprocess', L) > 0 then
      Fail('uPdfText must not reference TProcess');
    if Pos('pdftotext', L) > 0 then
      Fail('uPdfText must not reference pdftotext');
    if Pos('tesseract', L) > 0 then
      Fail('uPdfText must not reference tesseract');
    if (Pos(', process', L) > 0) or (Pos('uses process', L) > 0) then
      Fail('uPdfText must not use Process unit');
  finally
    SL.Free;
  end;
end;

begin
  TestExtractorHello;
  TestIngestHello;
  TestNotPdfFile;
  TestShortTextLayer;
  TestPathEscape;
  TestPdfUnitHygiene;
  WriteLn('PDF ingest tests passed.');
end.