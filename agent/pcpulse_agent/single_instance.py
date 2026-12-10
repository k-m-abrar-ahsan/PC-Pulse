"""One agent per user session, and manual launches handed to the elevated logon task."""

from __future__ import annotations

import logging
import subprocess
import sys

log = logging.getLogger(__name__)

MUTEX_NAME = "Local\\PCPulseAgent"
_ERROR_ALREADY_EXISTS = 183
_ERROR_ACCESS_DENIED = 5  # the mutex exists but belongs to the elevated agent
_NO_WINDOW = 0x08000000


class InstanceLock:
    """A named mutex held for the life of the process (Windows only; a no-op elsewhere)."""

    def __init__(self, name: str = MUTEX_NAME) -> None:
        self.name = name
        self._handle = None

    def acquire(self) -> bool:
        """True if this is the only instance."""
        if sys.platform != "win32":
            return True
        import ctypes

        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel32.CreateMutexW.restype = ctypes.c_void_p
        handle = kernel32.CreateMutexW(None, False, self.name)
        if not handle:
            # Access denied: an elevated agent owns it. Anything else: can't tell, so run.
            return ctypes.get_last_error() != _ERROR_ACCESS_DENIED
        if ctypes.get_last_error() == _ERROR_ALREADY_EXISTS:
            kernel32.CloseHandle(ctypes.c_void_p(handle))
            return False
        self._handle = handle
        return True

    def release(self) -> None:
        if self._handle is not None:
            import ctypes

            ctypes.windll.kernel32.CloseHandle(ctypes.c_void_p(self._handle))
            self._handle = None


def should_hand_off(is_admin: bool, from_task: bool, task_exists: bool) -> bool:
    """Start through the logon task instead, so the agent gets admin rights without UAC.

    Never from the task itself (``--from-task``): if the task can't elevate (a standard
    user account), the agent just runs without admin instead of relaunching forever.
    """
    return not is_admin and not from_task and task_exists


def run_task(task_name: str) -> bool:
    r = subprocess.run(
        ["schtasks", "/Run", "/TN", task_name],
        capture_output=True,
        text=True,
        creationflags=_NO_WINDOW,
        check=False,
    )
    if r.returncode != 0:
        log.warning("Could not start the logon task: %s", (r.stdout or r.stderr).strip())
    return r.returncode == 0
