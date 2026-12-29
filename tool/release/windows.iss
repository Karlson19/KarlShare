; Makes karlshare-windows-setup.exe. Run by tool/release/windows.ps1.
#define Bundle "..\..\build\windows\x64\runner\Release"

[Setup]
AppId={{6B0C2A5E-6B0E-4C1B-9E0B-6C61726C7368}
AppName=KarlShare
AppVersion={#Version}
AppPublisher=Karlson Achegeba
AppPublisherURL=https://github.com/Karlson19/KarlShare
; For this person only, so it asks nobody for an administrator.
PrivilegesRequired=lowest
DefaultDirName={autopf}\KarlShare
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\karlshare.exe
OutputDir=..\..\dist
OutputBaseFilename=karlshare-windows-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: desktop; Description: "Put KarlShare on the desktop"

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\KarlShare"; Filename: "{app}\karlshare.exe"
Name: "{autodesktop}\KarlShare"; Filename: "{app}\karlshare.exe"; Tasks: desktop

[Run]
Filename: "{app}\karlshare.exe"; Description: "Open KarlShare"; Flags: nowait postinstall skipifsilent
