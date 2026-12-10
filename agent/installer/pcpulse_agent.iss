; Inno Setup 6 script for the PC Pulse agent.
;
;   cd agent
;   python scripts/fetch_lhm.py
;   python scripts/make_icon.py
;   pyinstaller --noconfirm pcpulse_agent.spec
;   iscc installer\pcpulse_agent.iss          -> installer\Output\PCPulseAgentSetup-<version>.exe
;
; (scripts\package.ps1 runs all of these.)
;
; Installs to Program Files\PCPulse, opens TCP 8765 and UDP 8766 for private networks only,
; creates the "PCPulse Agent" logon task (elevated, so CPU temperatures work without a UAC
; prompt at every boot) and starts the agent. Uninstall removes all of it; the config
; folder (%APPDATA%\PCPulse, with the PIN) is kept unless the user chooses to remove it.

#define AppName "PC Pulse Agent"
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#define ExeName "PCPulseAgent.exe"
#define TaskName "PCPulse Agent"
#define Dist "..\dist\PCPulseAgent"

[Setup]
AppId={{7F17C3D9-94E8-4C17-ADDB-CFE353A89A54}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=PC Pulse
DefaultDirName={autopf}\PCPulse
DefaultGroupName=PC Pulse
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=Output
OutputBaseFilename=PCPulseAgentSetup-{#AppVersion}
SetupIconFile=..\build\pcpulse.ico
UninstallDisplayIcon={app}\{#ExeName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=no

[Tasks]
Name: "autostart"; Description: "Start the agent when I sign in (runs elevated for CPU temperatures)"
Name: "firewall"; Description: "Allow the PC Pulse app on private networks (TCP 8765, UDP 8766)"

[Files]
Source: "{#Dist}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\PC Pulse Agent"; Filename: "{app}\{#ExeName}"
Name: "{group}\PC Pulse Agent logs"; Filename: "{userappdata}\PCPulse\logs"
Name: "{group}\Uninstall PC Pulse Agent"; Filename: "{uninstallexe}"

[Run]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""PC Pulse Agent (TCP)"""; Flags: runhidden; Tasks: firewall
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""PC Pulse Agent (UDP discovery)"""; Flags: runhidden; Tasks: firewall
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""PC Pulse Agent (TCP)"" dir=in action=allow protocol=TCP localport=8765 profile=private program=""{app}\{#ExeName}"""; Flags: runhidden; StatusMsg: "Adding firewall rules..."; Tasks: firewall
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""PC Pulse Agent (UDP discovery)"" dir=in action=allow protocol=UDP localport=8766 profile=private program=""{app}\{#ExeName}"""; Flags: runhidden; Tasks: firewall
Filename: "{app}\{#ExeName}"; Parameters: "--autostart on"; Flags: runhidden waituntilterminated; StatusMsg: "Creating the logon task..."; Tasks: autostart
; With the task, start through it: the agent runs elevated without a UAC prompt.
Filename: "{sys}\schtasks.exe"; Parameters: "/Run /TN ""{#TaskName}"""; Description: "Start PC Pulse Agent now"; Flags: postinstall runhidden nowait; Tasks: autostart
Filename: "{app}\{#ExeName}"; Description: "Start PC Pulse Agent now"; Flags: postinstall nowait runasoriginaluser; Tasks: not autostart

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM {#ExeName}"; Flags: runhidden; RunOnceId: "StopAgent"
Filename: "{app}\{#ExeName}"; Parameters: "--autostart off"; Flags: runhidden waituntilterminated; RunOnceId: "DeleteTask"
Filename: "{sys}\schtasks.exe"; Parameters: "/Delete /F /TN ""{#TaskName}"""; Flags: runhidden; RunOnceId: "DeleteTaskFallback"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""PC Pulse Agent (TCP)"""; Flags: runhidden; RunOnceId: "FwTcp"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""PC Pulse Agent (UDP discovery)"""; Flags: runhidden; RunOnceId: "FwUdp"

[UninstallDelete]
Type: filesandordirs; Name: "{app}"

[Code]
procedure StopRunningAgent();
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#ExeName}', '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  // Upgrading: the running agent holds its files open.
  StopRunningAgent();
  Result := '';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    if MsgBox('Also delete the agent''s settings and logs (%APPDATA%\PCPulse)? ' +
              'Paired phones will need the new PIN if you reinstall.',
              mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      DelTree(ExpandConstant('{userappdata}\PCPulse'), True, True, True);
end;
