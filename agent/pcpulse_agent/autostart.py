"""Start at logon via a Task Scheduler task with highest privileges (no UAC prompt at boot).

The task is created from XML rather than with ``schtasks /SC ONLOGON`` flags, because the
flag form keeps Task Scheduler's defaults: stop the task after 72 hours, don't start on
battery and stop when the laptop is unplugged. None of that suits an always-on agent.
"""

from __future__ import annotations

import getpass
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from xml.sax.saxutils import escape

TASK_NAME = "PCPulse Agent"
FROM_TASK = "--from-task"  # tells the agent it was started by the task (no hand-off)
_NO_WINDOW = 0x08000000  # CREATE_NO_WINDOW


def launch_target() -> tuple[str, str]:
    """(program, arguments) that start the agent with its tray icon."""
    if getattr(sys, "frozen", False):
        return sys.executable, FROM_TASK
    # Development: run the package with the windowless interpreter of this environment.
    exe = Path(sys.executable)
    pythonw = exe.with_name("pythonw.exe")
    return str(pythonw if pythonw.exists() else exe), f"-m pcpulse_agent {FROM_TASK}"


def launch_command() -> str:
    program, args = launch_target()
    return f'"{program}" {args}'.strip()


def current_user() -> str:
    domain = os.environ.get("USERDOMAIN")
    user = os.environ.get("USERNAME") or getpass.getuser()
    return f"{domain}\\{user}" if domain else user


def task_xml(program: str, args: str, user: str, workdir: str) -> str:
    """Task Scheduler XML: at this user's logon, elevated, no time limit, also on battery."""
    e = escape
    return f"""<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>PC Pulse hardware agent: streams sensor data to the PC Pulse app</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>{e(user)}</UserId>
      <Delay>PT10S</Delay>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>{e(user)}</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>false</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>{e(program)}</Command>
      <Arguments>{e(args)}</Arguments>
      <WorkingDirectory>{e(workdir)}</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"""


def _schtasks(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["schtasks", *args], capture_output=True, text=True, creationflags=_NO_WINDOW, check=False
    )


def is_enabled() -> bool:
    if sys.platform != "win32":
        return False
    return _schtasks("/Query", "/TN", TASK_NAME).returncode == 0


def set_enabled(enabled: bool) -> tuple[bool, str]:
    """Create or delete the logon task. Creating it needs administrator rights."""
    if sys.platform != "win32":
        return False, "Start with Windows is only available on Windows"
    if enabled:
        program, args = launch_target()
        xml = task_xml(program, args, current_user(), str(Path(program).parent))
        fd, path = tempfile.mkstemp(suffix=".xml")
        try:
            with os.fdopen(fd, "w", encoding="utf-16") as f:
                f.write(xml)
            r = _schtasks("/Create", "/TN", TASK_NAME, "/XML", path, "/F")
        finally:
            Path(path).unlink(missing_ok=True)
    else:
        r = _schtasks("/Delete", "/TN", TASK_NAME, "/F")
    msg = (r.stdout or r.stderr).strip()
    if r.returncode != 0 and enabled and "denied" in msg.lower():
        msg = "Run the agent as administrator to change this (the task runs elevated)."
    return r.returncode == 0, msg
