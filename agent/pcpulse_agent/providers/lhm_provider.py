"""CPU temperatures/clock/power, GPUs, SSD health and fans via LibreHardwareMonitorLib.

The .NET Framework build of LibreHardwareMonitorLib is loaded with pythonnet from
``agent/lib`` (see ``scripts/fetch_lhm.py``). Each sample, the .NET sensor tree is copied
into plain :class:`Hw`/:class:`Sensor` objects, and :func:`map_hardware` (pure Python,
unit-tested without Windows) turns that into a partial v1 snapshot.

CPU load, memory, drives and I/O rates come from psutil, as the PRD's metric table says,
so this provider doesn't report them.
"""

from __future__ import annotations

import contextlib
import logging
import os
import re
import sys
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .. import platform_info as pi
from .base import ProviderUnavailable, Reading, SensorProvider

log = logging.getLogger(__name__)

GPU_TYPES = {"GpuNvidia", "GpuAmd", "GpuIntel"}

WARN_NOT_ADMIN = (
    "Not running as administrator: CPU temperature, clock and power, motherboard fans and "
    "SSD health are unavailable. Run the agent as administrator (the installed agent's "
    "logon task does this)."
)
WARN_PAWNIO = (
    "The CPU's own temperature sensor can't be read, even with administrator rights: the "
    "PawnIO driver is missing. Any CPU temperature shown is an approximate motherboard "
    'reading. To fix it, run the PC Pulse Agent installer again and tick "Install the '
    'PawnIO driver" (or install it from https://pawnio.eu), then restart the agent.'
)
WARN_NO_LIB = (
    "Hardware sensor library not found, so temperatures, GPU and SSD health are "
    "unavailable. Run 'python scripts/fetch_lhm.py' (developers) or reinstall PC Pulse."
)


@dataclass
class Sensor:
    type: str
    name: str
    value: float | None


@dataclass
class Hw:
    type: str
    name: str
    ident: str = ""
    sensors: list[Sensor] = field(default_factory=list)
    sub: list[Hw] = field(default_factory=list)

    def walk(self) -> Iterable[Hw]:
        yield self
        for s in self.sub:
            yield from s.walk()

    def find(self, stype: str, *names: str, positive: bool = False) -> float | None:
        """Value of the first named sensor of this type that has a reading."""
        for name in names:
            for s in self.sensors:
                if s.type == stype and s.name == name and _ok(s.value, positive):
                    return s.value
        return None

    def matching(self, stype: str, pattern: re.Pattern[str]) -> list[tuple[re.Match[str], float]]:
        out = []
        for s in self.sensors:
            m = pattern.match(s.name)
            if s.type == stype and m and _ok(s.value, False):
                out.append((m, s.value))
        return out


def _ok(v: float | None, positive: bool) -> bool:
    if v is None or v != v:  # NaN
        return False
    return v > 0 if positive else True


def _r(v: float | None, nd: int = 1) -> float | None:
    return None if v is None else round(float(v), nd)


def _i(v: float | None) -> int | None:
    return None if v is None else round(float(v))


# --- mapping (pure) -------------------------------------------------------------------

_CORE = re.compile(r"^(?:CPU )?Core #(\d+)$")
_CCD = re.compile(r"^CCD ?#?(\d+)(?: \(Tdie\))?$")
_CPU_TEMP_NAMES = (
    "CPU Package",
    "Core (Tctl/Tdie)",
    "Core (Tdie)",
    "Tdie",
    "Core (Tctl)",
    "Tctl",
    "CPU Cores",
    "Core Max",
    "Core Average",
)


def map_cpu(cpu: Hw) -> dict[str, Any]:
    cores = sorted(cpu.matching("Temperature", _CORE), key=lambda mv: int(mv[0].group(1)))
    if not cores:
        cores = sorted(cpu.matching("Temperature", _CCD), key=lambda mv: int(mv[0].group(1)))
    core_temps = [round(v, 1) for _, v in cores]
    temp = cpu.find("Temperature", *_CPU_TEMP_NAMES, positive=True)
    if temp is None and core_temps:
        temp = max(core_temps)
    clocks = [v for _, v in cpu.matching("Clock", _CORE) if v > 0]
    return {
        "name": cpu.name or None,
        "temp_c": _r(temp),
        "per_core_temp_c": core_temps or None,
        "clock_mhz": _i(max(clocks)) if clocks else None,
        # 0 W means "no access" (no admin/driver), never a real reading.
        "power_w": _r(cpu.find("Power", "CPU Package", "Package", positive=True)),
    }


def map_gpu(gpu: Hw) -> dict[str, Any]:
    used = gpu.find("SmallData", "GPU Memory Used")
    total = gpu.find("SmallData", "GPU Memory Total", positive=True)
    if total is None:
        total = gpu.find("SmallData", "D3D Dedicated Memory Total", positive=True)
        used = gpu.find("SmallData", "D3D Dedicated Memory Used")
    if total is None and gpu.type == "GpuIntel":
        # Integrated graphics: shared system memory is its VRAM.
        total = gpu.find("SmallData", "D3D Shared Memory Total", positive=True)
        used = gpu.find("SmallData", "D3D Shared Memory Used")
    fan_rpm = gpu.find("Fan", "GPU Fan", "GPU Fan 1")
    if fan_rpm is None:
        fans = [s.value for s in gpu.sensors if s.type == "Fan" and _ok(s.value, False)]
        fan_rpm = fans[0] if fans else None
    return {
        "name": gpu.name or None,
        "load_pct": _r(gpu.find("Load", "GPU Core", "D3D 3D")),
        "temp_c": _r(gpu.find("Temperature", "GPU Core", positive=True)),
        "hotspot_c": _r(gpu.find("Temperature", "GPU Hot Spot", positive=True)),
        "vram_used_mb": _i(used),
        "vram_total_mb": _i(total),
        "clock_mhz": _i(gpu.find("Clock", "GPU Core", positive=True)),
        "power_w": _r(gpu.find("Power", "GPU Package", "GPU Power", "GPU Core", positive=True)),
        "fan_rpm": _i(fan_rpm),
        "fan_pct": _i(gpu.find("Control", "GPU Fan", "GPU Fan 1")),
    }


def map_storage(disk: Hw, disk_id: str) -> dict[str, Any]:
    temp = disk.find("Temperature", "Temperature", "Composite Temperature", positive=True)
    if temp is None:
        temps = [s.value for s in disk.sensors if s.type == "Temperature" and _ok(s.value, True)]
        temp = temps[0] if temps else None
    life = disk.find("Level", "Remaining Life", "Life Remaining")
    if life is None:
        used = disk.find("Level", "Percentage Used")
        life = None if used is None else 100 - used
    if life is not None:
        life = min(100.0, max(0.0, life))
    return {
        "id": disk_id,
        "model": disk.name or None,
        "temp_c": _r(temp),
        "life_pct": _i(life),
        "written_gb": _i(disk.find("Data", "Data Written", "Total Bytes Written", "Host Writes")),
    }


def _norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


def storage_ids(disks: list[Hw], disk_numbers: dict[int, str]) -> list[str | None]:
    """Physical-disk ids (``diskN``, as psutil and the drive mapping use) for LHM disks.

    Matches by model name against Windows' disk list (``Index -> Model``); two identical
    models are paired up in order. Falls back to a trailing number in the LHM identifier.
    """
    by_model: dict[str, list[int]] = {}
    for idx in sorted(disk_numbers):
        by_model.setdefault(_norm(disk_numbers[idx]), []).append(idx)
    ids: list[str | None] = []
    for d in disks:
        free = by_model.get(_norm(d.name))
        if free:
            ids.append(f"disk{free.pop(0)}")
            continue
        m = re.search(r"/(\d+)$", d.ident)
        ids.append(f"disk{m.group(1)}" if m else None)
    return ids


def map_hardware(nodes: list[Hw], disk_numbers: dict[int, str] | None = None) -> Reading:
    """Turn the LHM tree into a partial snapshot."""
    all_hw = [h for n in nodes for h in n.walk()]
    reading: Reading = {}
    cpu = next((h for h in all_hw if h.type == "Cpu"), None)
    if cpu is not None:
        reading["cpu"] = map_cpu(cpu)
    reading["gpus"] = [map_gpu(h) for h in all_hw if h.type in GPU_TYPES]

    storage = [h for h in all_hw if h.type == "Storage"]
    disks = []
    for hw, disk_id in zip(storage, storage_ids(storage, disk_numbers or {}), strict=True):
        if disk_id is not None:
            disks.append(map_storage(hw, disk_id))
    # Disks LHM can't see (no admin rights) still get their model from Windows' disk list.
    known = {d["id"] for d in disks}
    for idx, model in sorted((disk_numbers or {}).items()):
        if f"disk{idx}" not in known and model:
            disks.append({"id": f"disk{idx}", "model": model})
    reading["disks"] = disks

    fans = []
    for h in all_hw:
        if h.type in ("Motherboard", "SuperIO", "Cooler", "EmbeddedController"):
            fans += [
                {"name": s.name, "rpm": _i(s.value)}
                for s in h.sensors
                if s.type == "Fan" and _ok(s.value, False)
            ]
    reading["fans"] = fans
    return reading


# --- .NET glue ------------------------------------------------------------------------


def find_lib_dir() -> Path | None:
    """Where LibreHardwareMonitorLib.dll lives: env override, frozen app, or agent/lib."""
    candidates = []
    if os.environ.get("PCPULSE_LIB_DIR"):
        candidates.append(Path(os.environ["PCPULSE_LIB_DIR"]))
    if getattr(sys, "frozen", False):
        candidates.append(Path(getattr(sys, "_MEIPASS", Path(sys.executable).parent)) / "lib")
        candidates.append(Path(sys.executable).parent / "lib")
    candidates.append(Path(__file__).resolve().parents[2] / "lib")
    return next((c for c in candidates if (c / "LibreHardwareMonitorLib.dll").exists()), None)


_resolver_installed = False


def _load_assembly(lib: Path) -> Any:
    """Load LHM into the .NET Framework runtime and return its Computer class."""
    global _resolver_installed
    import pythonnet

    with contextlib.suppress(RuntimeError):  # a runtime is already loaded
        pythonnet.load("netfx")
    import clr
    from System import AppDomain, ResolveEventHandler
    from System.Reflection import Assembly, AssemblyName

    if not _resolver_installed:
        # .NET Framework only probes the python.exe folder and has no binding redirects
        # here, so resolve every dependency by simple name from lib/, whatever version
        # was asked for.
        def resolve(_sender: Any, args: Any) -> Any:
            p = lib / f"{AssemblyName(args.Name).Name}.dll"
            return Assembly.LoadFrom(str(p)) if p.exists() else None

        AppDomain.CurrentDomain.AssemblyResolve += ResolveEventHandler(resolve)
        _resolver_installed = True

    clr.AddReference(str(lib / "LibreHardwareMonitorLib.dll"))
    from LibreHardwareMonitor.Hardware import Computer

    return Computer


def _windows_disk_numbers() -> dict[int, str]:
    """``{Index: Model}`` of physical disks, from WMI (no admin needed)."""
    try:
        import clr

        clr.AddReference("System.Management")
        from System.Management import ManagementObjectSearcher

        out = {}
        q = ManagementObjectSearcher("SELECT Index, Model FROM Win32_DiskDrive")
        try:
            for o in q.Get():
                out[int(o["Index"])] = str(o["Model"] or "")
        finally:
            q.Dispose()
        return out
    except Exception as exc:
        log.debug("Win32_DiskDrive query failed: %s", exc)
        return {}


def _copy_tree(hw: Any) -> Hw:
    return Hw(
        type=str(hw.HardwareType),
        name=str(hw.Name or ""),
        ident=str(hw.Identifier),
        sensors=[
            Sensor(
                str(s.SensorType), str(s.Name or ""), None if s.Value is None else float(s.Value)
            )
            for s in hw.Sensors
        ],
        sub=[_copy_tree(sub) for sub in hw.SubHardware],
    )


def _update(hw: Any) -> None:
    hw.Update()
    for sub in hw.SubHardware:
        _update(sub)


class LhmProvider(SensorProvider):
    name = "lhm"

    #: Samples to wait before deciding CPU temperature is really missing.
    PAWNIO_GRACE_READS = 3

    def __init__(self) -> None:
        self._computer: Any = None
        self._admin = False
        self._disk_numbers: dict[int, str] = {}
        self._reads = 0
        self._saw_cpu_temp = False
        self._fans_seen: set[str] = set()

    def open(self) -> None:
        if not pi.IS_WINDOWS:
            raise ProviderUnavailable("LibreHardwareMonitor is Windows-only", warn=False)
        lib = find_lib_dir()
        if lib is None:
            raise ProviderUnavailable(WARN_NO_LIB)
        try:
            computer_cls = _load_assembly(lib)
        except Exception as exc:
            raise ProviderUnavailable(f"Hardware sensor library failed to load: {exc}") from exc
        self._admin = pi.is_admin()
        c = computer_cls()
        c.IsCpuEnabled = True
        c.IsGpuEnabled = True
        c.IsMotherboardEnabled = True
        c.IsStorageEnabled = True
        c.IsControllerEnabled = True
        c.IsMemoryEnabled = False  # psutil covers memory
        c.IsNetworkEnabled = False  # psutil covers network
        c.IsPsuEnabled = False
        c.IsBatteryEnabled = False
        c.Open()
        self._computer = c
        self._disk_numbers = _windows_disk_numbers()
        log.info("LibreHardwareMonitor loaded from %s (admin: %s)", lib, self._admin)

    def read_tree(self) -> list[Hw]:
        nodes = []
        for hw in self._computer.Hardware:
            try:
                _update(hw)
                nodes.append(_copy_tree(hw))
            except Exception as exc:  # one bad device must not hide the others
                log.debug("Updating %s failed: %s", hw.Name, exc)
        return nodes

    def read(self) -> Reading:
        reading = map_hardware(self.read_tree(), self._disk_numbers)
        self._reads += 1
        if (reading.get("cpu") or {}).get("temp_c") is not None:
            self._saw_cpu_temp = True
        # Hide fan headers that have never spun (nothing plugged in).
        for f in reading["fans"]:
            if f["rpm"]:
                self._fans_seen.add(f["name"])
        reading["fans"] = [f for f in reading["fans"] if f["name"] in self._fans_seen]
        return reading

    def warnings(self) -> list[str]:
        if not self._admin:
            return [WARN_NOT_ADMIN]
        if self._reads >= self.PAWNIO_GRACE_READS and not self._saw_cpu_temp:
            return [WARN_PAWNIO]
        return []

    def close(self) -> None:
        if self._computer is not None:
            try:
                self._computer.Close()
            finally:
                self._computer = None
