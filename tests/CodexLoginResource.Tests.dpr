program CodexLoginResourceTests;

{$APPTYPE CONSOLE}

uses System.SysUtils, System.Classes, System.IOUtils, Winapi.Windows,
  Dashboard.CodexLogin in '..\Dashboard.CodexLogin.pas';

procedure Check(const AValue: Boolean; const AText: string);
begin
  if not AValue then raise Exception.Create(AText);
end;

var Module: HMODULE; Directory, Extracted, Again: string;
    Expected, Actual: TBytes; G: TGUID; Rejected: Boolean;
begin
  try
    Check(ParamCount = 2, 'Usage: <EXE> <source login script>');
    CreateGUID(G);
    Directory := TPath.Combine(TPath.GetTempPath, 'DashboardLoginTest-' + GUIDToString(G));
    Module := LoadLibraryEx(PChar(ExpandFileName(ParamStr(1))), 0, LOAD_LIBRARY_AS_DATAFILE);
    Check(Module <> 0, 'EXE resources cannot be loaded');
    try
      Extracted := ExtractCodexLoginScript(Directory, Module);
      Expected := TFile.ReadAllBytes(ParamStr(2));
      Actual := TFile.ReadAllBytes(Extracted);
      Check((Length(Expected) > 0) and (Length(Expected) = Length(Actual)), 'Script length mismatch');
      Check(CompareMem(@Expected[0], @Actual[0], Length(Expected)), 'Extracted script differs from source');
      Again := ExtractCodexLoginScript(Directory, Module);
      Check(Again = Extracted, 'Identical script must reuse its versioned file');
      Actual[0] := Actual[0] xor 1;
      TFile.WriteAllBytes(Extracted, Actual);
      Rejected := False;
      try ExtractCodexLoginScript(Directory, Module)
      except on E: EReadError do Rejected := True end;
      Check(Rejected, 'Modified local helper must not be executed or silently reused');
      Writeln('CODEX_LOGIN_RESOURCE_OK: exact embedded script, repeat extraction, modification rejected.');
    finally
      FreeLibrary(Module);
      { Only the one generated file and its unique test directory are removed. }
      if TFile.Exists(Extracted) then TFile.Delete(Extracted);
      if TDirectory.Exists(Directory) then TDirectory.Delete(Directory, False);
    end;
  except
    on E: Exception do begin Writeln('FAIL: ', E.Message); ExitCode := 1 end;
  end;
end.
