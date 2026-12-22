; Revline for Windows: Setup.exe built by the "Builds" workflow (Inno Setup 6).
;
;   ISCC.exe /DAppVersion=0.1.13-header.1 /DFileVersion=0.1.13.13 ^
;            /DBuildDir=<...>\app\build\windows\x64\runner\Release ^
;            /DOutDir=<...> app\windows\installer\revline.iss
;
; Installs for the current user by default (no admin prompt) into
; %LOCALAPPDATA%\Programs\Revline; the first page offers "all users" instead.
; A newer Setup installs over the old one (same AppId), closing a running
; Revline first. Uninstalling removes the program only: drives, logs, packs
; and settings live in the user's own folders and are kept.

#ifndef AppVersion
  #define AppVersion "0.0.0-dev"
#endif
#ifndef FileVersion
  #define FileVersion "0.0.0.0"
#endif
#ifndef BuildDir
  #define BuildDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutDir
  #define OutDir "..\..\build\installer"
#endif

[Setup]
; Never change AppId: it is how a new Setup finds and replaces an installed Revline.
AppId={{6AE075F7-5D67-4057-8C67-7274CF44096C}
AppName=Revline
AppVersion={#AppVersion}
AppVerName=Revline {#AppVersion}
AppPublisher=Revline
VersionInfoVersion={#FileVersion}
VersionInfoTextVersion={#AppVersion}
VersionInfoProductTextVersion={#AppVersion}
VersionInfoProductName=Revline
VersionInfoDescription=Revline Setup
DefaultDirName={autopf}\Revline
DefaultGroupName=Revline
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
MinVersion=10.0
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\revline.exe
UninstallDisplayName=Revline
OutputDir={#OutDir}
OutputBaseFilename=Revline-Setup-{#AppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; The whole Flutter release folder: revline.exe, the engine and plugin DLLs, data\,
; and the Visual C++ runtime DLLs the workflow copies in beside them.
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Revline"; Filename: "{app}\revline.exe"
Name: "{autodesktop}\Revline"; Filename: "{app}\revline.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\revline.exe"; Description: "{cm:LaunchProgram,Revline}"; Flags: nowait postinstall skipifsilent
