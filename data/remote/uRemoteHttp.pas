unit uRemoteHttp;

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils, uAppDatabase, uSecurityManager;

type
  IRemoteHttp = interface
    ['{D30578CA-2594-4711-E6DB-F7283AE8BC0D}']
    function PostJson(const AUrl, ABearer, AJson: string; ATimeoutMs: Integer;
      out AResponse, AError: string; out AStatus: Integer): Boolean;
  end;

function CreateRemoteHttp: IRemoteHttp;
function RemoteEndpointReady(const APrefix: string; out AUrl, ABearer: string): Boolean;

implementation

uses
  Classes, fphttpclient, uSslRuntime
  {$IFNDEF MSWINDOWS}
  , opensslsockets, sslsockets, ssockets
  {$ENDIF}
  ;

const
  S_REMOTE_HTTP_FAILED = 'remote http failed';

type
  TFpRemoteHttp = class(TInterfacedObject, IRemoteHttp)
  public
    function PostJson(const AUrl, ABearer, AJson: string; ATimeoutMs: Integer;
      out AResponse, AError: string; out AStatus: Integer): Boolean;
  end;

{$IFNDEF MSWINDOWS}
type
  TRemoteSslBridge = class
  public
    SniHost: string;
    procedure OnGetSocket(Sender: TObject; const UseSSL: Boolean; out AHandler: TSocketHandler);
  end;

var
  GRemoteSslBridge: TRemoteSslBridge;

procedure TRemoteSslBridge.OnGetSocket(Sender: TObject; const UseSSL: Boolean;
  out AHandler: TSocketHandler);
begin
  if not UseSSL then begin
    AHandler := nil;
    Exit;
  end;
  AHandler := TSSLSocketHandler.GetDefaultHandler;
  if SniHost <> '' then
    TSSLSocketHandler(AHandler).CertificateData.HostName := SniHost;
end;
{$ENDIF}

function RemoteHostFromUrl(const AUrl: string): string;
var
  S, Authority: string;
  SlashPos, ColonPos: SizeInt;
begin
  Result := '';
  S := Trim(AUrl);
  if SameText(Copy(S, 1, 8), 'https://') then
    Authority := Copy(S, 9, MaxInt)
  else if SameText(Copy(S, 1, 7), 'http://') then
    Authority := Copy(S, 8, MaxInt)
  else
    Exit;
  SlashPos := Pos('/', Authority);
  if SlashPos > 0 then
    Authority := Copy(Authority, 1, SlashPos - 1);
  ColonPos := Pos(':', Authority);
  if ColonPos > 0 then
    Authority := Copy(Authority, 1, ColonPos - 1);
  Result := Authority;
end;

function CreateRemoteHttp: IRemoteHttp;
begin
  Result := TFpRemoteHttp.Create;
end;

function RemoteEndpointReady(const APrefix: string; out AUrl, ABearer: string): Boolean;
var
  V, Stored: string;
begin
  Result := False;
  AUrl := '';
  ABearer := '';
  TAppDatabase.OpenGlobal;
  if not TAppDatabase.GlobalSettings.TryGet(APrefix + '.enabled', V) then
    Exit;
  if V <> '1' then
    Exit;
  if not TAppDatabase.GlobalSettings.TryGet(APrefix + '.url', AUrl) then
    Exit;
  AUrl := Trim(AUrl);
  if AUrl = '' then
    Exit;
  if TAppDatabase.GlobalSettings.TryGet(APrefix + '.api_key', Stored) then
    ABearer := DecryptSecret(Stored);
  Result := True;
end;

function TFpRemoteHttp.PostJson(const AUrl, ABearer, AJson: string; ATimeoutMs: Integer;
  out AResponse, AError: string; out AStatus: Integer): Boolean;
var
  Client: TFPHTTPClient;
  BodyStream, OutStream: TStringStream;
  Ms: Integer;
begin
  Result := False;
  AResponse := '';
  AError := '';
  AStatus := 0;
  if Trim(AUrl) = '' then begin
    AError := S_REMOTE_HTTP_FAILED;
    Exit;
  end;
  Ms := ATimeoutMs;
  if Ms < 1000 then
    Ms := 5000;
  {$IFNDEF MSWINDOWS}
  if (Pos('https://', LowerCase(Trim(AUrl))) > 0) and not EnsureOpenSslAvailable then begin
    AError := S_REMOTE_HTTP_FAILED;
    Exit;
  end;
  {$ENDIF}
  Client := TFPHTTPClient.Create(nil);
  OutStream := TStringStream.Create('', fmCreate);
  BodyStream := TStringStream.Create(AJson, fmOpenRead);
  try
    try
      Client.AllowRedirect := True;
      Client.IOTimeout := Ms;
      Client.ConnectTimeout := Ms;
      Client.AddHeader('Accept', 'application/json');
      Client.AddHeader('Content-Type', 'application/json');
      if ABearer <> '' then
        Client.AddHeader('Authorization', 'Bearer ' + ABearer);
      {$IFNDEF MSWINDOWS}
      GRemoteSslBridge.SniHost := RemoteHostFromUrl(AUrl);
      Client.OnGetSocketHandler := @GRemoteSslBridge.OnGetSocket;
      {$ENDIF}
      Client.RequestBody := BodyStream;
      BodyStream := nil;
      try
        Client.Post(AUrl, OutStream);
      finally
        Client.RequestBody := nil;
      end;
      AStatus := Client.ResponseStatusCode;
      AResponse := OutStream.DataString;
      if (AStatus < 200) or (AStatus > 299) then begin
        AError := S_REMOTE_HTTP_FAILED;
        Exit;
      end;
      Result := True;
    except
      on E: Exception do
        AError := S_REMOTE_HTTP_FAILED;
    end;
  finally
    if BodyStream <> nil then
      BodyStream.Free;
    OutStream.Free;
    Client.Free;
  end;
end;

initialization
  {$IFNDEF MSWINDOWS}
  GRemoteSslBridge := TRemoteSslBridge.Create;
  {$ENDIF}

finalization
  {$IFNDEF MSWINDOWS}
  GRemoteSslBridge.Free;
  {$ENDIF}

end.