; Inno Setup 6 script for the PC Pulse app on Windows (a second-screen dashboard).
;
;   cd app
;   flutter build windows --release
;   iscc installer\pcpulse_app.iss            -> installer\Output\PCPulseAppSetup-<version>.exe
;
; Per-user install (no admin needed). The app only makes outgoing connections, so it needs
; no firewall rule beyond the prompt Windows may show for discovery replies.

#define AppName "PC Pulse"
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define ExeName "pcpulse.exe"
#define Release "..\build\windows\x64\runner\Release"

[Setup]
AppId={{AF8F291E-9883-4644-B555-625C36C7016A}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=PC Pulse
DefaultDirName={autopf}\PC Pulse
DefaultGroupName=PC Pulse
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=Output
OutputBaseFilename=PCPulseAppSetup-{#AppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#ExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#Release}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\PC Pulse"; Filename: "{app}\{#ExeName}"
Name: "{autodesktop}\PC Pulse"; Filename: "{app}\{#ExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#ExeName}"; Description: "Start PC Pulse"; Flags: postinstall nowait skipifsilent
