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
;
; PawnIO: LibreHardwareMonitor needs this kernel driver to read the CPU's own temperature
; sensor. Its setup has no redistribution licence, so it isn't bundled: when the "pawnio"
; task is ticked, setup downloads the pinned release below from GitHub, checks its SHA-256
; and runs it silently before the agent starts. The task is only offered when PawnIO isn't
; installed yet. Uninstalling the agent leaves PawnIO in place, as other monitoring tools
; (LibreHardwareMonitor, FanControl...) share it; it has its own entry in Installed apps.
; To update it, change the version and hash (sha256sum PawnIO_setup.exe).

#define AppName "PC Pulse Agent"
#ifndef AppVersion
  #define AppVersion "0.2.0"
#endif
#define ExeName "PCPulseAgent.exe"
#define TaskName "PCPulse Agent"
#define Dist "..\dist\PCPulseAgent"
#define PawnIOVersion "2.2.0"
#define PawnIOUrl "https://github.com/namazso/PawnIO.Setup/releases/download/" + PawnIOVersion + "/PawnIO_setup.exe"
#define PawnIOSha256 "1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032"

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
Name: "pawnio"; Description: "Install the PawnIO driver, so the agent can read the CPU temperature (downloads PawnIO {#PawnIOVersion}, 3.3 MB, from github.com)"; Check: PawnIONeeded

[Files]
Source: "{#Dist}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\PC Pulse Agent"; Filename: "{app}\{#ExeName}"
Name: "{group}\PC Pulse Agent logs"; Filename: "{userappdata}\PCPulse\logs"
Name: "{group}\Uninstall PC Pulse Agent"; Filename: "{uninstallexe}"

[Run]
; PawnIO first, so the driver is there when the agent starts below.
Filename: "{tmp}\PawnIO_setup.exe"; Parameters: "-install -silent"; Flags: runhidden waituntilterminated; StatusMsg: "Installing the PawnIO driver..."; Tasks: pawnio; Check: PawnIODownloaded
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
var
  DownloadPage: TDownloadWizardPage;

function PawnIOInstalled(): Boolean;
begin
  Result := RegKeyExists(HKLM64, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO');
end;

function PawnIONeeded(): Boolean;
var
  Version: TWindowsVersion;
begin
  GetWindowsVersionEx(Version);
  // PawnIO needs Windows 10 1809 (build 17763) or later.
  Result := (Version.Build >= 17763) and not PawnIOInstalled();
end;

function PawnIODownloaded(): Boolean;
begin
  Result := FileExists(ExpandConstant('{tmp}\PawnIO_setup.exe'));
end;

// Downloads and verifies PawnIO's setup into {tmp}. Never fails the install: without
// PawnIO the agent still runs, with an approximate CPU temperature and a warning.
procedure DownloadPawnIO();
begin
  if PawnIODownloaded() then
    Exit;
  try
    if WizardSilent() then
      DownloadTemporaryFile('{#PawnIOUrl}', 'PawnIO_setup.exe', '{#PawnIOSha256}', nil)
    else begin
      DownloadPage.Clear;
      DownloadPage.Add('{#PawnIOUrl}', 'PawnIO_setup.exe', '{#PawnIOSha256}');
      DownloadPage.Show;
      try
        DownloadPage.Download;
      finally
        DownloadPage.Hide;
      end;
    end;
  except
    Log('PawnIO download failed: ' + GetExceptionMessage);
    if not WizardSilent() then
      MsgBox('PawnIO could not be downloaded (' + GetExceptionMessage + ').' + #13#10#13#10 +
             'Setup will continue without it: the CPU temperature will be an approximate ' +
             'motherboard reading. You can install PawnIO later from https://pawnio.eu.',
             mbInformation, MB_OK);
  end;
end;

procedure InitializeWizard();
begin
  DownloadPage := CreateDownloadPage('Downloading PawnIO',
    'Setup is downloading the PawnIO driver from GitHub.', nil);
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  if (CurPageID = wpReady) and WizardIsTaskSelected('pawnio') then
    DownloadPawnIO();
  Result := True;
end;

procedure StopRunningAgent();
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#ExeName}', '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  // Silent installs skip the wizard pages, so download here instead.
  if WizardIsTaskSelected('pawnio') then
    DownloadPawnIO();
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
