#define MyAppName "FluxLoc"
#define MyAppExeName "FluxLoc.exe"
#define MyAppURL "https://www.nodeloc.com/"
#ifndef BundleDir
#define BundleDir "..\build\windows\x64\runner\Release"
#endif

#if !FileExists(BundleDir + "\" + MyAppExeName)
  #error Build FluxLoc with FLUXLOC_WINDOWS=1 first.
#endif
#define MyAppVersion GetVersionNumbersString(BundleDir + "\" + MyAppExeName)

[Setup]
AppId={{6D46580D-DC9D-4F51-BF51-08F145AF8C19}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisherURL={#MyAppURL}
AppComments=NodeLoc client
VersionInfoVersion={#MyAppVersion}
VersionInfoProductName={#MyAppName}
VersionInfoDescription={#MyAppName} - NodeLoc client installer
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableDirPage=no
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=FluxLoc-{#MyAppVersion}-windows-x86_64-setup
Compression=lzma
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "chinesesimplified"; MessagesFile: "ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
chinesesimplified.FluxDOFolder=该目录已安装 FluxDO。请选择独立的 FluxLoc 安装目录。
english.FluxDOFolder=FluxDO is installed in this folder. Choose a separate folder for FluxLoc.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BundleDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BundleDir}\*"; Excludes: "\fluxdo.exe,\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if FileExists(AddBackslash(ExpandConstant('{app}')) + 'fluxdo.exe') then
    Result := CustomMessage('FluxDOFolder');
end;
