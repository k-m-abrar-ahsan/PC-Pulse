"""Start at logon via a Task Scheduler task with highest privileges (no UAC prompt at boot)."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

TASK_NAME = "PCPulse Agent"
_NO_WINDOW = 0x08000000  # CREATE_NO_WINDOW


def launch_command() -> str:
    if getattr(sys, "frozen", False):
        return f'"{sys.executable}"'
    # Development: run the package with the windowless interpreter of this environment.
    exe = Path(sys.executable)
    pythonw = exe.with_name("pythonw.exe")
    return f'"{pythonw if pythonw.exists() else exe}" -m pcpulse_agent'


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
        r = _schtasks(
            "/Create",
            "/TN",
            TASK_NAME,
            "/TR",
            launch_command(),
            "/SC",
            "ONLOGON",
            "/RL",
            "HIGHEST",
            "/F",
        )
    else:
        r = _schtasks("/Delete", "/TN", TASK_NAME, "/F")
    msg = (r.stdout or r.stderr).strip()
    if r.returncode != 0 and enabled and "denied" in msg.lower():
        msg = "Run the agent as administrator to change this (the task runs elevated)."
    return r.returncode == 0, msg
