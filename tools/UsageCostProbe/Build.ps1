[CmdletBinding()]
param([string]$DelphiBin = "${env:ProgramFiles(x86)}\Embarcadero\Studio\37.0\bin")
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$output = Join-Path $repo '_bin\UsageCostProbe'
$dcu = Join-Path $repo '_dcu\UsageCostProbe'
New-Item -ItemType Directory -Force -Path $output,$dcu | Out-Null
& (Join-Path $DelphiBin 'dcc64.exe') -B -Q --codepage:65001 `
  '-NSSystem;Xml;Data;Datasnap;Web;Soap;Winapi;System.Win;Data.Win;Datasnap.Win;Web.Win;Soap.Win;Xml.Win;Bde' `
  "-U$repo" "-N0$dcu" "-E$output" (Join-Path $PSScriptRoot 'UsageCostProbe.dpr')
if($LASTEXITCODE -ne 0) { throw 'Build der Testanwendung fehlgeschlagen' }
foreach($name in @('probe_app.pyw','probe_engine.py','README.txt')) {
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $output $name) -Force
}
Write-Output (Join-Path $output 'UsageCostProbe.exe')
