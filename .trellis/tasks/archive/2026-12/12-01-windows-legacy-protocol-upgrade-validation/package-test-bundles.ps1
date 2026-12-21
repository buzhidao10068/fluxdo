param(
  [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
)

$ErrorActionPreference = 'Stop'
$workspaceRoot = (Resolve-Path -LiteralPath $Workspace).Path
$upgradeRoot = Join-Path $workspaceRoot 'build\windows-upgrade'
$outputRoot = Join-Path $upgradeRoot 'physical-test'
$candidateRelease = Join-Path $workspaceRoot 'build\windows\x64\runner\Release'
$compiler = Join-Path $upgradeRoot 'inno-compiler\{app}\ISCC.exe'
$icon = Join-Path $workspaceRoot 'windows\runner\resources\app_icon.ico'
$scriptRoot = $PSScriptRoot

foreach ($requiredPath in @($compiler, $icon, (Join-Path $outputRoot 'FluxLoc-legacy-0.2.29-test\FluxLoc.exe'), (Join-Path $candidateRelease 'FluxLoc.exe'))) {
  if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
    throw "Required path not found: $requiredPath"
  }
}

$stagedLegacy = Join-Path $outputRoot 'FluxLoc-legacy-0.2.29-test'
$stagedCandidate = Join-Path $outputRoot 'FluxLoc-candidate-0.0.1-test'
$candidateExe = Join-Path $candidateRelease 'FluxLoc.exe'
if ((Get-FileHash -LiteralPath $candidateExe -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath (Join-Path $stagedCandidate 'FluxLoc.exe') -Algorithm SHA256).Hash) {
  throw 'Staged candidate executable does not match the current FluxLoc 0.0.1+1 Windows build.'
}
$candidateApp = Join-Path $stagedCandidate 'data\app.so'
if ((Get-FileHash -LiteralPath (Join-Path $candidateRelease 'data\app.so') -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $candidateApp -Algorithm SHA256).Hash) {
  throw 'Staged Flutter payload does not match the current Windows build.'
}
$candidateArgsPath = Join-Path (Split-Path -Parent $candidateRelease) 'windows-x64-release.json'
$generatedConfig = Join-Path $workspaceRoot 'windows\flutter\ephemeral\generated_config.cmake'
if (-not (Test-Path -LiteralPath $generatedConfig -PathType Leaf)) {
  throw "Flutter generated configuration not found: $generatedConfig"
}
$configText = Get-Content -LiteralPath $generatedConfig -Raw -Encoding UTF8
if ($configText -notmatch 'DART_DEFINES=([^"\r\n]*)') {
  throw 'Flutter generated configuration does not contain DART_DEFINES.'
}
$dartDefines = @($Matches[1].Split(',') | ForEach-Object {
    try {
      [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_))
    } catch {
      throw "Invalid base64 value in Flutter DART_DEFINES: $_"
    }
  })
if ($dartDefines -notcontains 'FLUXLOC_PROTOCOL_UPGRADE_VALIDATION=true') {
  throw 'Candidate must be built with FLUXLOC_PROTOCOL_UPGRADE_VALIDATION=true to prevent shared Documents/temp cleanup.'
}
if (-not (Test-Path -LiteralPath (Join-Path $candidateRelease 'FluxLoc.exe') -PathType Leaf)) {
  throw 'Candidate must be the FluxLoc Windows build, not a FluxDO release build.'
}

$issDirectory = Join-Path $scriptRoot 'physical-test-iss'
New-Item -ItemType Directory -Force -Path $issDirectory | Out-Null
$legacyIss = Join-Path $issDirectory 'legacy.iss'
$candidateIss = Join-Path $issDirectory 'candidate.iss'
$legacySetup = Join-Path $outputRoot 'FluxLoc-legacy-0.2.29-test-setup.exe'
$candidateSetup = Join-Path $outputRoot 'FluxLoc-candidate-0.0.1-test-setup.exe'
foreach ($path in @($legacySetup, $candidateSetup)) {
  if (Test-Path -LiteralPath $path) {
    $resolvedPath = (Resolve-Path -LiteralPath $path).Path
    if (-not $resolvedPath.StartsWith($outputRoot, [StringComparison]::OrdinalIgnoreCase)) {
      throw "Installer output resolves outside the generated test output: $resolvedPath"
    }
  }
}

$installGuard = @'

[Code]
function GetFileAttributes(lpFileName: String): LongWord;
  external 'GetFileAttributesW@kernel32.dll stdcall';

function IsReparsePoint(const Path: String): Boolean;
var
  Attributes: LongWord;
begin
  Attributes := GetFileAttributes(Path);
  Result := (Attributes <> $FFFFFFFF) and ((Attributes and $400) <> 0);
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  InstallPath: String;
begin
  InstallPath := 'D:\Apps\FluxLocUpgradeTest';
  Result := True;
  if CurPageID <> wpReady then
    Exit;
  Result := False;
  if (CompareText(ExpandConstant('{app}'), InstallPath) <> 0) or
    IsReparsePoint('D:\Apps') or IsReparsePoint(InstallPath) then begin
    MsgBox('This test setup can only install to D:\Apps\FluxLocUpgradeTest. Directory links are not allowed.', mbError, MB_OK);
    Exit;
  end;

#ifdef LegacyTest
  if DirExists(InstallPath) then begin
    MsgBox('The test directory must not already exist. Keep existing application directories intact.', mbError, MB_OK);
    Exit;
  end;
#else
  if not FileExists(InstallPath + '\FluxLoc.exe') then begin
    MsgBox('Launch the legacy test client once before installing this update.', mbError, MB_OK);
    Exit;
  end;
  if IsReparsePoint(InstallPath) then begin
    MsgBox('The test installation directory became a directory link.', mbError, MB_OK);
    Exit;
  end;
#endif
  Result := True;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExpectedCommand: String;
  Command: String;
  InstallPath: String;
begin
  Result := '';
#ifndef LegacyTest
  InstallPath := 'D:\Apps\FluxLocUpgradeTest';
  ExpectedCommand := '"D:\Apps\FluxLocUpgradeTest\FluxLoc.exe" "%1"';
  if not RegQueryStringValue(HKCU, 'Software\Classes\discourse\shell\open\command', '', Command) or
    (CompareText(Command, ExpectedCommand) <> 0) then begin
    Result := 'The discourse protocol command must point to the legacy test executable.';
    Exit;
  end;
  if not RegQueryStringValue(HKCU, 'Software\Classes\fluxdo\shell\open\command', '', Command) or
    (CompareText(Command, ExpectedCommand) <> 0) then begin
    Result := 'The fluxdo protocol command must point to the legacy test executable.';
    Exit;
  end;
#endif
end;
'@
$legacy = @'
#define TestRoot "__TEST_ROOT__"
#define ProductName "FluxLoc Upgrade Test (legacy)"
#define ProductVersion "0.2.29"
#define ExeName "FluxLoc.exe"
#define LegacyTest

[Setup]
AppId={{6D46580D-DC9D-4F51-BF51-08F145AF8C19}
AppName={#ProductName}
AppVersion={#ProductVersion}
AppVerName={#ProductName} {#ProductVersion}
AppPublisher=Local upgrade validation
VersionInfoVersion=0.2.29.0
VersionInfoProductName=FluxLoc Upgrade Test
DefaultDirName=D:\Apps\FluxLocUpgradeTest
UsePreviousAppDir=no
DefaultGroupName=FluxLoc Upgrade Test
DisableDirPage=yes
DisableProgramGroupPage=yes
Uninstallable=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UseSetupLdr=no
Compression=lzma2/ultra64
SolidCompression=yes
OutputDir=__OUTPUT_DIR__
OutputBaseFilename=FluxLoc-legacy-0.2.29-test-setup
SetupIconFile={#SetupIcon}
CloseApplications=no
ChangesAssociations=no

[Files]
Source: "{#TestRoot}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs


[Registry]
Root: HKCU; Subkey: "Software\Classes\discourse"; ValueType: string; ValueName: ""; ValueData: "URL:discourse Protocol"
Root: HKCU; Subkey: "Software\Classes\discourse"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\discourse\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#ExeName}"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\fluxdo"; ValueType: string; ValueName: ""; ValueData: "URL:fluxdo Protocol"
Root: HKCU; Subkey: "Software\Classes\fluxdo"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\fluxdo\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#ExeName}"" ""%1"""

[Icons]
Name: "{group}\FluxLoc Upgrade Test"; Filename: "{app}\{#ExeName}"

'@
$candidate = @'
#define TestRoot "__TEST_ROOT__"
#define ProductName "FluxLoc Upgrade Test"
#define ProductVersion "0.0.1"
#define ExeName "FluxLoc.exe"

[Setup]
AppId={{6D46580D-DC9D-4F51-BF51-08F145AF8C19}
AppName={#ProductName}
AppVersion={#ProductVersion}
AppVerName={#ProductName} {#ProductVersion}
AppPublisher=Local upgrade validation
VersionInfoVersion=0.0.1.1
VersionInfoProductName=FluxLoc Upgrade Test
DefaultDirName=D:\Apps\FluxLocUpgradeTest
UsePreviousAppDir=no
DefaultGroupName=FluxLoc Upgrade Test
DisableDirPage=yes
DisableProgramGroupPage=yes
Uninstallable=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UseSetupLdr=no
Compression=lzma2/ultra64
SolidCompression=yes
OutputDir=__OUTPUT_DIR__
OutputBaseFilename=FluxLoc-candidate-0.0.1-test-setup
SetupIconFile={#SetupIcon}
CloseApplications=no
RestartApplications=no
ChangesAssociations=no

[Files]
Source: "{#TestRoot}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\FluxLoc Upgrade Test"; Filename: "{app}\{#ExeName}"
'@
$innoLegacyStage = $stagedLegacy.Replace('\', '/')
$innoCandidateStage = $stagedCandidate.Replace('\', '/')
$innoOutputRoot = $outputRoot.Replace('\', '/')
$legacy = $legacy.Replace('__TEST_ROOT__', $innoLegacyStage).Replace('__OUTPUT_DIR__', $innoOutputRoot).Replace('{#SetupIcon}', $icon) + "`r`n" + $installGuard
$candidate = $candidate.Replace('__TEST_ROOT__', $innoCandidateStage).Replace('__OUTPUT_DIR__', $innoOutputRoot).Replace('{#SetupIcon}', $icon) + "`r`n" + $installGuard
if ($candidate -match '(?m)^\[Registry\]') { throw 'Candidate installer must never write protocol registry values.' }
if ($candidate -notmatch '(?m)^#ifndef LegacyTest\s+InstallPath := ''D:\\Apps\\FluxLocUpgradeTest'';') { throw 'Candidate installer is missing the legacy protocol preflight.' }
Set-Content -LiteralPath $legacyIss -Value $legacy -Encoding ASCII
Set-Content -LiteralPath $candidateIss -Value $candidate -Encoding ASCII

Push-Location $issDirectory
try {
  & $compiler $legacyIss
  if ($LASTEXITCODE -ne 0) { throw "Legacy ISCC compilation failed with exit code $LASTEXITCODE" }
  & $compiler $candidateIss
  if ($LASTEXITCODE -ne 0) { throw "Candidate ISCC compilation failed with exit code $LASTEXITCODE" }
} finally {
  Pop-Location
}

$legacyInfo = (Get-Item -LiteralPath $legacySetup).VersionInfo
$candidateInfo = (Get-Item -LiteralPath $candidateSetup).VersionInfo
if ($legacyInfo.ProductVersion.Trim() -ne '0.2.29') { throw "Unexpected legacy setup version $($legacyInfo.ProductVersion)" }
if ($candidateInfo.ProductVersion.Trim() -ne '0.0.1') { throw "Unexpected candidate setup version $($candidateInfo.ProductVersion)" }
Get-FileHash -LiteralPath $legacySetup,$candidateSetup -Algorithm SHA256 | Select-Object Path,Hash
