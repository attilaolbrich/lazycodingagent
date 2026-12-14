unit uUrlSafety;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TResolveProc = function(const AHost: string): string of object;

function UrlIsSafe(const AUrl: string; AResolve: TResolveProc; out AReason: string): Boolean;
function OsResolveHostsComma(const AHost: string): string;

implementation

uses
  Classes, Sockets, uWebFetchTypes, uWebFetchUrl, uHostDnsResolve;

function IsDigit(C: Char): Boolean; inline;
begin
  Result := C in ['0'..'9'];
end;

function HostLooksLikeIPv4(const Host: string): Boolean;
var
  I, Dots, PartLen: Integer;
begin
  if Host = '' then Exit(False);
  Dots := 0;
  PartLen := 0;
  for I := 1 to Length(Host) do
  begin
    if Host[I] = '.' then
    begin
      if PartLen = 0 then Exit(False);
      Inc(Dots);
      PartLen := 0;
    end
    else if IsDigit(Host[I]) then
    begin
      Inc(PartLen);
      if PartLen > 3 then Exit(False);
    end
    else
      Exit(False);
  end;
  Result := (Dots = 3) and (PartLen > 0);
end;

function HostIsIpv6Literal(const Host: string): Boolean;
var
  H: string;
begin
  H := Host;
  if (Length(H) >= 2) and (H[1] = '[') and (H[Length(H)] = ']') then
    H := Copy(H, 2, Length(H) - 2);
  Result := Pos(':', H) > 0;
end;

function IpLiteralHostAllowed(const AHost: string): Boolean;
var
  Parsed: TWebFetchUrl;
  ErrKind: TWebFetchErrorKind;
  ErrMsg: string;
  Probe, H: string;
begin
  H := AHost;
  if (Length(H) >= 2) and (H[1] = '[') and (H[Length(H)] = ']') then
    H := Copy(H, 2, Length(H) - 2);
  if Pos(':', H) > 0 then
    Probe := 'http://[' + H + ']/'
  else
    Probe := 'http://' + H + '/';
  if not ParseWebFetchUrl(Probe, Parsed, ErrKind, ErrMsg) then
    Exit(False);
  Result := ValidateWebFetchTarget(Parsed, ErrKind, ErrMsg);
end;

function ResolvedIpStringAllowed(const AAddr: string): Boolean;
var
  Host: string;
begin
  Host := Trim(AAddr);
  if Host = '' then
    Exit(False);
  if Pos(':', Host) > 0 then
  begin
    if (Length(Host) >= 2) and (Host[1] <> '[') then
      Host := '[' + Host + ']';
  end;
  Result := IpLiteralHostAllowed(Host);
end;

function SplitCommaList(const S: string): TStringList;
var
  I: Integer;
  Part: string;
begin
  Result := TStringList.Create;
  Part := '';
  for I := 1 to Length(S) do
  begin
    if S[I] = ',' then
    begin
      if Trim(Part) <> '' then
        Result.Add(Trim(Part));
      Part := '';
    end
    else
      Part := Part + S[I];
  end;
  if Trim(Part) <> '' then
    Result.Add(Trim(Part));
end;

function SchemeBlockedPrefix(const AUrl: string): Boolean;
var
  L: string;
begin
  L := LowerCase(Trim(AUrl));
  Result :=
    (Copy(L, 1, 5) = 'file:') or
    (Copy(L, 1, 4) = 'ftp:') or
    (Copy(L, 1, 8) = 'gopher:') or
    (Copy(L, 1, 11) = 'javascript:');
end;

function UrlIsSafe(const AUrl: string; AResolve: TResolveProc; out AReason: string): Boolean;
var
  Parsed: TWebFetchUrl;
  ErrKind: TWebFetchErrorKind;
  ErrMsg, Host, Resolved: string;
  Parts: TStringList;
  I: Integer;
begin
  AReason := '';
  Result := False;
  if Trim(AUrl) = '' then
  begin
    AReason := 'blocked address';
    Exit;
  end;
  if SchemeBlockedPrefix(AUrl) then
  begin
    AReason := 'blocked address';
    Exit;
  end;
  if not ParseWebFetchUrl(AUrl, Parsed, ErrKind, ErrMsg) then
  begin
    AReason := 'blocked address';
    Exit;
  end;
  Host := Parsed.Host;
  if SameText(Host, 'metadata.google.internal') then
  begin
    AReason := 'blocked address';
    Exit;
  end;
  if HostIsBlockedName(Host) then
  begin
    AReason := 'blocked address';
    Exit;
  end;

  if HostLooksLikeIPv4(Host) or HostIsIpv6Literal(Host) then
  begin
    if IpLiteralHostAllowed(Host) then
      Exit(True);
    AReason := 'blocked address';
    Exit;
  end;

  if not Assigned(AResolve) then
  begin
    AReason := 'blocked address';
    Exit;
  end;

  Resolved := Trim(AResolve(Host));
  if Resolved = '' then
  begin
    AReason := 'blocked address';
    Exit;
  end;

  Parts := SplitCommaList(Resolved);
  try
    if Parts.Count = 0 then
    begin
      AReason := 'blocked address';
      Exit;
    end;
    for I := 0 to Parts.Count - 1 do
      if not ResolvedIpStringAllowed(Parts[I]) then
      begin
        AReason := 'blocked address';
        Exit;
      end;
    Result := True;
  finally
    Parts.Free;
  end;
end;

function OsResolveHostsComma(const AHost: string): string;
var
  Addrs4: array[0..MaxHostResolveAddr - 1] of THostAddr;
  Addrs6: array[0..MaxHostResolveAddr - 1] of THostAddr6;
  N4, N6, I: Integer;
  V4: Cardinal;
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    N4 := ResolveHostAddresses4(AHost, Addrs4);
    for I := 0 to N4 - 1 do
    begin
      V4 := ntohl(LongWord(Addrs4[I]));
      SL.Add(IntToStr((V4 shr 24) and $FF) + '.' +
        IntToStr((V4 shr 16) and $FF) + '.' +
        IntToStr((V4 shr 8) and $FF) + '.' +
        IntToStr(V4 and $FF));
    end;
    N6 := ResolveHostAddresses6(AHost, Addrs6);
    for I := 0 to N6 - 1 do
      SL.Add(string(HostAddrToStr6(Addrs6[I])));
    if SL.Count = 0 then
      Result := ''
    else
    begin
      Result := SL[0];
      for I := 1 to SL.Count - 1 do
        Result := Result + ',' + SL[I];
    end;
  finally
    SL.Free;
  end;
end;

end.