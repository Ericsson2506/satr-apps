; Built by .github/workflows/windows.yml with Inno Setup.
; Usage: iscc /DVersion=1.2.3 windows\installer.iss
[Setup]
AppId={{6E1B5C52-6E0F-4B53-9C6B-6C8C0B6E5A41}
AppName=SATR
AppVersion={#Version}
AppPublisher=SATR
VersionInfoVersion={#Version}
DefaultDirName={autopf}\SATR
DisableProgramGroupPage=yes
DisableDirPage=yes
; Installs for the current person only, so it needs no administrator.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\satr.exe
UninstallDisplayName=SATR
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
; Without a question, also when the app does not answer.
CloseApplications=force
OutputDir=..\build
OutputBaseFilename=satr-{#Version}-setup

[Languages]
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
; Offered only to those who have the program. The settings of the app can add and remove the buttons later.
Name: "opendeck"; Description: "Dodaj do OpenDeck"; GroupDescription: "Przyciski SATR:"; Flags: unchecked; Check: HasOpenDeck
Name: "hubdeck"; Description: "Dodaj do HubDeck"; GroupDescription: "Przyciski SATR:"; Flags: unchecked; Check: HasHubDeck

[InstallDelete]
; Files of the previous version that the new one may not have.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

; Not in an update, because the app keeps the buttons new by itself, and the person may have removed them.
Source: "..\build\windows\x64\runner\Release\opendeck\*"; DestDir: "{userappdata}\opendeck\plugins"; Flags: ignoreversion recursesubdirs createallsubdirs; Tasks: opendeck; Check: not StartAgain
Source: "..\build\windows\x64\runner\Release\opendeck\*"; DestDir: "{userappdata}\dev.hubdeck.app\plugins"; Flags: ignoreversion recursesubdirs createallsubdirs; Tasks: hubdeck; Check: not StartAgain

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM satr-opendeck.exe"; Flags: runhidden; RunOnceId: "opendeck"

[UninstallDelete]
Type: filesandordirs; Name: "{userappdata}\opendeck\plugins\pl.wnryba.satr.sdPlugin"
Type: filesandordirs; Name: "{userappdata}\dev.hubdeck.app\plugins\pl.wnryba.satr.sdPlugin"

[Registry]
; The app itself writes that it starts with Windows. This only takes it back when the app is removed.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "SATR"; ValueType: none; Flags: uninsdeletevalue

[Icons]
Name: "{autoprograms}\SATR"; Filename: "{app}\satr.exe"
Name: "{autodesktop}\SATR"; Filename: "{app}\satr.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\satr.exe"; Description: "{cm:LaunchProgram,SATR}"; Flags: nowait postinstall skipifsilent
; The app updates itself with /SILENT /RELAUNCH=1 and has to come back afterwards.
Filename: "{app}\satr.exe"; Flags: nowait skipifnotsilent; Check: StartAgain

[Code]
function HasOpenDeck: Boolean;
begin
  Result := DirExists(ExpandConstant('{userappdata}\opendeck'));
end;

function HasHubDeck: Boolean;
begin
  Result := DirExists(ExpandConstant('{userappdata}\dev.hubdeck.app'));
end;

function StartAgain: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;
