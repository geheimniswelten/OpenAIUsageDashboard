program UsageCostProbe;

{$APPTYPE CONSOLE}

uses
  System.SysUtils, System.Classes, System.DateUtils, System.JSON,
  System.IOUtils, System.Net.HttpClient, System.Net.URLClient, System.NetEncoding,
  Winapi.Windows, Winapi.ShellAPI, Winapi.WinRT, Dashboard.Secrets;

const
  BaseURL = 'https://api.openai.com/v1';

function Stamp: string;
begin
  Result := DateToISO8601(TTimeZone.Local.ToUniversalTime(Now), True);
end;

function Fetch(C: THTTPClient; const Key, Path, Query: string): TJSONObject;
var
  Headers: TNetHeaders;
  Reply: IHTTPResponse;
  Page: TJSONObject;
  Value: TJSONValue;
  Data, Rows: TJSONArray;
  PageCursor, URL, Body: string;
  Count, I, Code: Integer;
  More: Boolean;
begin
  Result := TJSONObject.Create;
  Result.AddPair('started_at', Stamp);
  Result.AddPair('ok', TJSONBool.Create(False));
  Data := TJSONArray.Create;
  Result.AddPair('data', Data);
  SetLength(Headers, 1);
  Headers[0] := TNameValuePair.Create('Authorization', 'Bearer ' + Key);
  PageCursor := '';
  Code := 0;
  Count := 0;
  try
    repeat
      Inc(Count);
      if Count > 64 then raise Exception.Create('Zu viele Ergebnisseiten');
      URL := BaseURL + Path + '?' + Query;
      if PageCursor <> '' then
        URL := URL + '&page=' + TNetEncoding.URL.Encode(PageCursor);
      Reply := C.Get(URL, nil, Headers);
      Code := Reply.StatusCode;
      if Code <> 200 then
        raise Exception.CreateFmt('HTTP %d bei %s', [Code, Path]);
      Body := Reply.ContentAsString(TEncoding.UTF8);
      if Length(Body) > 16000000 then raise Exception.Create('Antwort zu gross');
      Value := TJSONObject.ParseJSONValue(Body);
      if not (Value is TJSONObject) then
      begin
        Value.Free;
        raise Exception.Create('Ungueltige JSON-Antwort');
      end;
      Page := TJSONObject(Value);
      try
        Rows := Page.GetValue<TJSONArray>('data');
        if Rows = nil then raise Exception.Create('Ergebnisliste fehlt');
        { Transfer JSON ownership without converting numeric values to Double.
          The API may emit a decimal zero such as 0E-6176, which is valid JSON
          but rejected by Delphi's floating-point conversion during Clone. }
        while Rows.Count > 0 do Data.AddElement(Rows.Remove(0));
        More := Page.GetValue<Boolean>('has_more', False);
        if More then
        begin
          Value := Page.GetValue('next_page');
          if (Value = nil) or not (Value is TJSONString) or (Value.Value = '') or
            (Value.Value = PageCursor) then
            raise Exception.Create('Ungueltige Seitennavigation');
          PageCursor := Value.Value;
        end;
      finally
        Page.Free;
      end;
    until not More;
    Result.RemovePair('ok').Free;
    Result.AddPair('ok', TJSONBool.Create(True));
  except
    on E: Exception do
    begin
      { No response bodies or authentication headers are persisted. }
      Result.AddPair('error', StringReplace(E.Message, Key, '[geschuetzt]', [rfReplaceAll]));
      while Data.Count > 0 do Data.Remove(0).Free;
    end;
  end;
  Result.AddPair('status', TJSONNumber.Create(Code));
  Result.AddPair('pages', TJSONNumber.Create(Count));
  Result.AddPair('received_at', Stamp);
end;

procedure Launch;
var Python, Script: string; R: HINST;
begin
  ShowWindow(GetConsoleWindow, SW_HIDE);
  Python := TPath.Combine(GetEnvironmentVariable('USERPROFILE'),
    '.cache\codex-runtimes\codex-primary-runtime\dependencies\python\pythonw.exe');
  Script := TPath.Combine(ExtractFilePath(ParamStr(0)), 'probe_app.pyw');
  if not FileExists(Python) then
    raise Exception.Create('Python-Laufzeit fehlt: ' + Python);
  if not FileExists(Script) then raise Exception.Create('probe_app.pyw fehlt');
  R := ShellExecute(0, 'open', PChar(Python), PChar('"' + Script + '"'),
    PChar(ExtractFilePath(ParamStr(0))), SW_SHOWNORMAL);
  if NativeInt(R) <= 32 then raise Exception.Create('Testfenster konnte nicht gestartet werden');
end;

procedure Sample;
var
  Key, Err, Query, UsageQuery: string;
  StartUnix, EndUnix: Int64;
  Root, Costs, Usage: TJSONObject;
  C: THTTPClient;
begin
  if (ParamCount <> 3) or (ParamStr(2) <> '--start-unix') or
    not TryStrToInt64(ParamStr(3), StartUnix) then
    raise Exception.Create('Aufruf: --sample --start-unix <UTC-Unixsekunden>');
  EndUnix := DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now), True);
  if (StartUnix < 1577836800) or (StartUnix >= EndUnix) then
    raise Exception.Create('Ungueltiger Startzeitpunkt');
  if not TSecretStore.LoadAdminKey(Key, Err) then
    raise Exception.Create('Gespeicherter Dashboard-Admin-Key nicht verfuegbar. ' + Err);
  C := THTTPClient.Create;
  Root := TJSONObject.Create;
  try
    C.ConnectionTimeout := 10000;
    C.ResponseTimeout := 20000;
    C.HandleRedirects := False;
    Query := 'start_time=' + IntToStr(StartUnix) + '&end_time=' +
      IntToStr(EndUnix) + '&bucket_width=1d&limit=31';
    Costs := Fetch(C, Key, '/organization/costs', Query + '&group_by=line_item');
    Root.AddPair('costs', Costs);
    UsageQuery := Query + '&group_by=model&group_by=batch&group_by=service_tier';
    Usage := Fetch(C, Key, '/organization/usage/completions', UsageQuery);
    if Usage.GetValue<Integer>('status', 0) = 400 then
    begin
      Usage.Free;
      Usage := Fetch(C, Key, '/organization/usage/completions', Query + '&group_by=model&group_by=batch');
      Usage.AddPair('grouping_note', 'service_tier nicht verfuegbar');
    end;
    Root.AddPair('usage', Usage);
    Root.AddPair('observed_at', Stamp);
    Root.AddPair('range_start', TJSONNumber.Create(StartUnix));
    Root.AddPair('range_end', TJSONNumber.Create(EndUnix));
    Writeln(Root.ToJSON);
  finally
    Root.Free;
    C.Free;
    Key := '';
  end;
end;

begin
  SetTextCodePage(Output, CP_UTF8);
  if Assigned(InitProc) then TProcedure(InitProc);
  try
    if ParamCount = 0 then Launch
    else if ParamStr(1) = '--sample' then Sample
    else raise Exception.Create('Unbekannter Aufruf');
  except
    on E: Exception do
    begin
      if ParamCount = 0 then MessageBox(0, PChar(E.Message), 'API-Kostentest', MB_OK or MB_ICONERROR)
      else
      begin
        with TJSONObject.Create do
        try
          AddPair('error', E.Message);
          Writeln(ToJSON);
        finally Free end;
      end;
      ExitCode := 1;
    end;
  end;
  { Cached WinRT factories are released by unit finalization. Keep their
    apartment alive until then; Windows releases it when the process exits. }
end.
