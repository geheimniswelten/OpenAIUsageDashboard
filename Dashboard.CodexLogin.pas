unit Dashboard.CodexLogin;

interface

uses System.SysUtils, Winapi.Windows;

type
  TDashboardCodexLogin = class
  private
    FProcess: THandle;
  public
    destructor Destroy; override;
    function Active: Boolean;
    function Start(out AError: string): Boolean;
    function Poll(out ASucceeded: Boolean): Boolean;
  end;

function ExtractCodexLoginScript(const ADirectory: string;
  const AModule: HMODULE = 0): string;

implementation

uses System.Classes, System.IOUtils, System.Hash;

function ExtractCodexLoginScript(const ADirectory: string;
  const AModule: HMODULE): string;
var
  Stream: TResourceStream;
  Module: HMODULE;
  Bytes, Existing: TBytes;
  Digest: string;
begin
  Module := AModule;
  if Module = 0 then Module := HInstance;
  Stream := TResourceStream.Create(Module, 'CODEX_LOGIN_SCRIPT', RT_RCDATA);
  try
    SetLength(Bytes, Stream.Size);
    if Stream.Size > 0 then Stream.ReadBuffer(Bytes[0], Length(Bytes));
    Stream.Position := 0;
    Digest := THashSHA2.GetHashString(Stream);
  finally
    Stream.Free;
  end;
  if Length(Bytes) = 0 then
    raise EReadError.Create('Das eingebettete Anmeldeskript ist leer.');
  ForceDirectories(ADirectory);
  Result := TPath.Combine(ADirectory, 'Codex-ChatGPT-Anmeldung-' +
    Copy(Digest, 1, 16) + '.ps1');
  if TFile.Exists(Result) then
  begin
    Existing := TFile.ReadAllBytes(Result);
    if (Length(Existing) <> Length(Bytes)) or
      not CompareMem(@Existing[0], @Bytes[0], Length(Bytes)) then
      raise EReadError.Create('Die lokale Kopie des Anmeldeskripts wurde verändert.');
  end
  else
    TFile.WriteAllBytes(Result, Bytes);
end;

destructor TDashboardCodexLogin.Destroy;
begin
  { A user-controlled login may finish even if the dashboard is closed. }
  if FProcess <> 0 then CloseHandle(FProcess);
  inherited;
end;

function TDashboardCodexLogin.Active: Boolean;
begin
  Result := FProcess <> 0;
end;

function TDashboardCodexLogin.Start(out AError: string): Boolean;
var
  Script, Directory, PowerShell, CommandLine: string;
  SystemDirectory: array[0..MAX_PATH] of Char;
  Startup: TStartupInfo;
  Process: TProcessInformation;
begin
  Result := False;
  AError := '';
  if Active then
  begin
    AError := 'Die ChatGPT-Anmeldung läuft bereits.';
    Exit;
  end;
  try
    Directory := TPath.Combine(GetEnvironmentVariable('LOCALAPPDATA'),
      'OpenAIUsageDashboard\Helpers');
    Script := ExtractCodexLoginScript(Directory);
    if GetSystemDirectory(SystemDirectory, Length(SystemDirectory)) = 0 then
      RaiseLastOSError;
    PowerShell := TPath.Combine(string(SystemDirectory),
      'WindowsPowerShell\v1.0\powershell.exe');
    if not TFile.Exists(PowerShell) then
      raise EFileNotFoundException.Create('Windows PowerShell wurde nicht gefunden.');
    CommandLine := '"' + PowerShell + '" -NoProfile -ExecutionPolicy Bypass -File "' + Script + '"';
    UniqueString(CommandLine);
    FillChar(Startup, SizeOf(Startup), 0);
    Startup.cb := SizeOf(Startup);
    Startup.dwFlags := STARTF_USESHOWWINDOW;
    Startup.wShowWindow := SW_SHOWNORMAL;
    FillChar(Process, SizeOf(Process), 0);
    if not CreateProcess(PChar(PowerShell), PChar(CommandLine), nil, nil, False,
      CREATE_NEW_CONSOLE or CREATE_UNICODE_ENVIRONMENT, nil, PChar(Directory),
      Startup, Process) then RaiseLastOSError;
    CloseHandle(Process.hThread);
    FProcess := Process.hProcess;
    Result := True;
  except
    on E: Exception do AError := E.Message;
  end;
end;

function TDashboardCodexLogin.Poll(out ASucceeded: Boolean): Boolean;
var Code: DWORD;
begin
  Result := False;
  ASucceeded := False;
  if FProcess = 0 then Exit;
  if WaitForSingleObject(FProcess, 0) <> WAIT_OBJECT_0 then Exit;
  if GetExitCodeProcess(FProcess, Code) then ASucceeded := Code = 0;
  CloseHandle(FProcess);
  FProcess := 0;
  Result := True;
end;

end.
