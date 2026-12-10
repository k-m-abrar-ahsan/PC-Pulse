"""Small OS-specific lookups: CPU name, OS name, volume labels, drive-to-disk mapping.

Every function returns ``None`` instead of raising when the information isn't available.
"""

from __future__ import annotations

import contextlib
import functools
import logging
import platform
import re
import struct
import sys
from pathlib import Path

log = logging.getLogger(__name__)

IS_WINDOWS = sys.platform == "win32"


def is_admin() -> bool:
    """True when running elevated (Windows) or as root (elsewhere)."""
    try:
        if IS_WINDOWS:
            import ctypes

            return bool(ctypes.windll.shell32.IsUserAnAdmin())
        import os

        return os.geteuid() == 0
    except Exception:
        return False


def _reg_values(key_path: str, *names: str) -> dict[str, object]:
    import winreg

    out: dict[str, object] = {}
    with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key_path) as key:
        for name in names:
            with contextlib.suppress(OSError):
                out[name] = winreg.QueryValueEx(key, name)[0]
    return out


@functools.cache
def cpu_name() -> str | None:
    try:
        if IS_WINDOWS:
            vals = _reg_values(
                r"HARDWARE\DESCRIPTION\System\CentralProcessor\0", "ProcessorNameString"
            )
            name = vals.get("ProcessorNameString")
            if isinstance(name, str) and name.strip():
                return " ".join(name.split())
        elif Path("/proc/cpuinfo").exists():
            for line in Path("/proc/cpuinfo").read_text(errors="replace").splitlines():
                if line.lower().startswith("model name"):
                    return line.split(":", 1)[1].strip()
    except Exception as exc:  # pragma: no cover - platform specific
        log.debug("cpu_name lookup failed: %s", exc)
    return platform.processor() or None


@functools.cache
def os_name() -> str:
    try:
        if IS_WINDOWS:
            vals = _reg_values(
                r"SOFTWARE\Microsoft\Windows NT\CurrentVersion",
                "ProductName",
                "DisplayVersion",
                "CurrentBuildNumber",
            )
            product = str(vals.get("ProductName") or "Windows")
            build = int(str(vals.get("CurrentBuildNumber") or "0"))
            # Windows 11 still reports "Windows 10" in ProductName.
            if build >= 22000:
                product = product.replace("Windows 10", "Windows 11")
            version = vals.get("DisplayVersion")
            return f"{product} {version}" if version else product
        os_release = Path("/etc/os-release")
        if os_release.exists():
            m = re.search(r'^PRETTY_NAME="?([^"\n]+)"?', os_release.read_text(), re.M)
            if m:
                return m.group(1)
    except Exception as exc:  # pragma: no cover - platform specific
        log.debug("os_name lookup failed: %s", exc)
    return platform.platform(terse=True)


def volume_label(mount: str) -> str | None:
    """The volume label of a Windows drive root such as ``C:\\``."""
    if not IS_WINDOWS:
        return None
    import ctypes

    buf = ctypes.create_unicode_buffer(261)
    ok = ctypes.windll.kernel32.GetVolumeInformationW(
        ctypes.c_wchar_p(mount), buf, len(buf), None, None, None, None, 0
    )
    if not ok:
        return None
    return buf.value or None


_IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS = 0x00560000


@functools.lru_cache(maxsize=64)
def volume_disk_number(mount: str) -> int | None:
    """Physical disk number (as in ``\\\\.\\PhysicalDriveN``) holding a drive letter.

    For volumes spanning several disks, the first extent's disk is returned.
    """
    if not IS_WINDOWS or len(mount) < 2 or mount[1] != ":":
        return None
    import ctypes
    from ctypes import wintypes

    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateFileW.restype = wintypes.HANDLE
    k32.CreateFileW.argtypes = [
        wintypes.LPCWSTR,
        wintypes.DWORD,
        wintypes.DWORD,
        wintypes.LPVOID,
        wintypes.DWORD,
        wintypes.DWORD,
        wintypes.HANDLE,
    ]
    k32.DeviceIoControl.argtypes = [
        wintypes.HANDLE,
        wintypes.DWORD,
        wintypes.LPVOID,
        wintypes.DWORD,
        wintypes.LPVOID,
        wintypes.DWORD,
        ctypes.POINTER(wintypes.DWORD),
        wintypes.LPVOID,
    ]
    k32.CloseHandle.argtypes = [wintypes.HANDLE]

    share_rw, open_existing = 0x1 | 0x2, 3
    handle = k32.CreateFileW(f"\\\\.\\{mount[:2]}", 0, share_rw, None, open_existing, 0, None)
    if handle in (None, wintypes.HANDLE(-1).value):
        return None
    try:
        buf = ctypes.create_string_buffer(1024)
        returned = wintypes.DWORD()
        ok = k32.DeviceIoControl(
            handle,
            _IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS,
            None,
            0,
            buf,
            len(buf),
            ctypes.byref(returned),
            None,
        )
        if not ok or returned.value < 16:
            return None
        count = struct.unpack_from("<I", buf, 0)[0]
        if count < 1:
            return None
        # VOLUME_DISK_EXTENTS: DWORD count, 4 bytes padding, then DISK_EXTENT[] whose
        # first member is the DWORD DiskNumber.
        return struct.unpack_from("<I", buf, 8)[0]
    finally:
        k32.CloseHandle(handle)


def linux_disk_model(name: str) -> str | None:
    try:
        model = (Path("/sys/block") / name / "device" / "model").read_text().strip()
    except OSError:
        return None
    return model or None


_LINUX_VIRTUAL_BLOCK = re.compile(r"^(loop|ram|zram|dm-|md|sr|fd)")


def is_linux_whole_disk(name: str) -> bool:
    return Path("/sys/block", name).exists() and not _LINUX_VIRTUAL_BLOCK.match(name)
