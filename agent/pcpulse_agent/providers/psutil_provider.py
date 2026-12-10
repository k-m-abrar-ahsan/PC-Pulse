"""CPU load, memory, drives, disk and network rates, system info: via psutil on any OS.

On Linux this also reports temperatures and fans when ``psutil.sensors_*`` provides them
(best-effort Linux support). On Windows, temperatures and GPU data come from LHM/NVML.
"""

from __future__ import annotations

import logging
import re
import socket
import time
from collections.abc import Callable
from typing import Any

import psutil

from .. import platform_info as pi
from ..config import Config
from ..rates import RateTracker
from .base import Reading, SensorProvider

log = logging.getLogger(__name__)

#: Adapter-name substrings (lowercase) treated as virtual and hidden by default.
VIRTUAL_ADAPTER_PATTERNS = (
    "loopback",
    "vethernet",
    "virtualbox",
    "vmware",
    "hyper-v",
    "docker",
    "veth",
    "br-",
    "virbr",
    "isatap",
    "teredo",
    "6to4",
    "pseudo",
    "npcap",
    "tailscale",
    "zerotier",
    "wireguard",
    "openvpn",
    "tap-windows",
    "wintun",
    "bluetooth",
)
_SKIP_FSTYPES = {"squashfs", "overlay", "tmpfs", "devtmpfs", "iso9660", "udf"}
_WIN_DISK = re.compile(r"^PhysicalDrive(\d+)$", re.I)


def is_virtual_adapter(name: str) -> bool:
    low = name.lower()
    return low == "lo" or any(p in low for p in VIRTUAL_ADAPTER_PATTERNS)


def adapter_allowed(name: str, cfg: Config) -> bool:
    low = name.lower()
    if cfg.adapter_include and not any(s.lower() in low for s in cfg.adapter_include):
        return False
    if any(s.lower() in low for s in cfg.adapter_exclude):
        return False
    return cfg.include_virtual_adapters or not is_virtual_adapter(name)


def disk_id_for(io_name: str) -> str | None:
    """Map a psutil per-disk counter name to a schema disk id, or None to skip it."""
    m = _WIN_DISK.match(io_name)
    if m:
        return f"disk{m.group(1)}"
    if pi.IS_WINDOWS:
        return None
    return io_name if pi.is_linux_whole_disk(io_name) else None


class PsutilProvider(SensorProvider):
    name = "psutil"

    def __init__(self, cfg: Config | None = None, clock: Callable[[], float] = time.monotonic):
        self.cfg = cfg or Config()
        self._net = RateTracker(clock)
        self._disk = RateTracker(clock)
        self._failed: set[str] = set()

    def open(self) -> None:
        # The first cpu_percent(None) call only primes the counters.
        psutil.cpu_percent(interval=None)
        psutil.cpu_percent(interval=None, percpu=True)

    def read(self) -> Reading:
        out: Reading = {}
        for key, fn in (
            ("cpu", self._cpu),
            ("memory", self._memory),
            ("drives", self._drives),
            ("disks", self._disks),
            ("network", self._network),
            ("fans", self._fans),
            ("system", self._system),
        ):
            try:
                out[key] = fn()
                self._failed.discard(key)
            except Exception:
                if key not in self._failed:  # log each failure once, not every second
                    log.exception("psutil: reading %s failed", key)
                    self._failed.add(key)
        return out

    # --- sections -----------------------------------------------------------------

    def _cpu(self) -> dict[str, Any]:
        cpu: dict[str, Any] = {
            "name": pi.cpu_name(),
            "load_pct": round(psutil.cpu_percent(interval=None), 1),
            "per_core_load_pct": [round(x, 1) for x in psutil.cpu_percent(None, percpu=True)],
        }
        freq = psutil.cpu_freq()
        if freq and freq.current:
            cpu["clock_mhz"] = round(freq.current)
        temps = _sensors_temperatures()
        if temps:
            pkg, cores = _cpu_temps(temps)
            cpu["temp_c"] = pkg
            if cores:
                cpu["per_core_temp_c"] = cores
        return cpu

    def _memory(self) -> dict[str, Any]:
        vm = psutil.virtual_memory()
        sw = psutil.swap_memory()
        return {
            "used_bytes": vm.total - vm.available,
            "total_bytes": vm.total,
            "swap_used_bytes": sw.used,
            "swap_total_bytes": sw.total,
        }

    def _drives(self) -> list[dict[str, Any]]:
        drives = []
        for part in psutil.disk_partitions(all=False):
            if "cdrom" in part.opts or part.fstype.lower() in _SKIP_FSTYPES:
                continue
            if not pi.IS_WINDOWS and part.mountpoint.startswith(("/snap", "/boot/efi")):
                continue
            try:
                usage = psutil.disk_usage(part.mountpoint)
            except OSError:  # empty card reader, locked BitLocker volume...
                continue
            disk_no = pi.volume_disk_number(part.mountpoint) if pi.IS_WINDOWS else None
            drives.append(
                {
                    "mount": part.mountpoint,
                    "label": pi.volume_label(part.mountpoint),
                    "fs": part.fstype or None,
                    "total_bytes": usage.total,
                    "used_bytes": usage.used,
                    "disk_id": f"disk{disk_no}" if disk_no is not None else None,
                }
            )
        return drives

    def _disks(self) -> list[dict[str, Any]]:
        counters = psutil.disk_io_counters(perdisk=True) or {}
        values: dict[str, float] = {}
        ids: dict[str, str] = {}
        for io_name, c in counters.items():
            disk_id = disk_id_for(io_name)
            if disk_id is None:
                continue
            ids[disk_id] = io_name
            values[f"{disk_id}:r"] = c.read_bytes
            values[f"{disk_id}:w"] = c.write_bytes
        rates = self._disk.update(values)
        disks = []
        for disk_id in sorted(ids, key=_natural_key):
            disks.append(
                {
                    "id": disk_id,
                    "model": None if pi.IS_WINDOWS else pi.linux_disk_model(ids[disk_id]),
                    "read_bps": _round(rates[f"{disk_id}:r"]),
                    "write_bps": _round(rates[f"{disk_id}:w"]),
                }
            )
        return disks

    def _network(self) -> dict[str, Any]:
        counters = psutil.net_io_counters(pernic=True) or {}
        stats = psutil.net_if_stats()
        names = [
            n
            for n in counters
            if adapter_allowed(n, self.cfg) and (n not in stats or stats[n].isup)
        ]
        values: dict[str, float] = {}
        for n in names:
            values[f"{n}:up"] = counters[n].bytes_sent
            values[f"{n}:down"] = counters[n].bytes_recv
        rates = self._net.update(values)
        adapters = [
            {"name": n, "up_bps": _round(rates[f"{n}:up"]), "down_bps": _round(rates[f"{n}:down"])}
            for n in sorted(names)
        ]
        return {
            "up_bps": _sum_or_none(a["up_bps"] for a in adapters),
            "down_bps": _sum_or_none(a["down_bps"] for a in adapters),
            "adapters": adapters,
        }

    def _fans(self) -> list[dict[str, Any]]:
        fn = getattr(psutil, "sensors_fans", None)
        if fn is None:
            return []
        fans = []
        for chip, entries in (fn() or {}).items():
            for i, e in enumerate(entries):
                fans.append({"name": e.label or f"{chip} {i + 1}", "rpm": e.current})
        return fans

    def _system(self) -> dict[str, Any]:
        battery = psutil.sensors_battery() if hasattr(psutil, "sensors_battery") else None
        return {
            "hostname": socket.gethostname(),
            "os": pi.os_name(),
            "uptime_s": int(time.time() - psutil.boot_time()),
            "battery_pct": round(battery.percent) if battery else None,
            "on_ac": bool(battery.power_plugged)
            if battery and battery.power_plugged is not None
            else None,
        }


def _sensors_temperatures() -> dict[str, list[Any]]:
    fn = getattr(psutil, "sensors_temperatures", None)  # absent on Windows
    if fn is None:
        return {}
    try:
        return fn() or {}
    except Exception:
        return {}


def _cpu_temps(temps: dict[str, list[Any]]) -> tuple[float | None, list[float]]:
    for chip in ("coretemp", "k10temp", "zenpower", "cpu_thermal", "acpitz"):
        entries = temps.get(chip)
        if not entries:
            continue
        pkg = None
        cores = []
        for e in entries:
            label = (e.label or "").lower()
            if label.startswith(("package", "tctl", "tdie")) and pkg is None:
                pkg = e.current
            elif label.startswith("core"):
                cores.append(round(e.current, 1))
        if pkg is None:
            pkg = max(cores) if cores else entries[0].current
        return round(pkg, 1), cores
    return None, []


def _round(v: float | None) -> int | None:
    return None if v is None else round(v)


def _sum_or_none(values: Any) -> int | None:
    vals = [v for v in values if v is not None]
    return sum(vals) if vals else None


def _natural_key(s: str) -> tuple[Any, ...]:
    return tuple(int(t) if t.isdigit() else t for t in re.split(r"(\d+)", s))
