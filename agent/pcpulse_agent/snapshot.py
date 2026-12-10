"""Merge provider readings into the v1 snapshot schema, and run the sampling loop."""

from __future__ import annotations

import logging
import re
import threading
import time
from collections.abc import Callable, Iterable, Sequence
from typing import Any

from . import SCHEMA_VERSION, __version__
from .config import clamp_interval
from .providers.base import Reading, SensorProvider

log = logging.getLogger(__name__)

# Schema keys, in output order. Every field may be null.
CPU_KEYS = (
    "name",
    "load_pct",
    "per_core_load_pct",
    "temp_c",
    "per_core_temp_c",
    "clock_mhz",
    "power_w",
)
GPU_KEYS = (
    "name",
    "load_pct",
    "temp_c",
    "hotspot_c",
    "vram_used_mb",
    "vram_total_mb",
    "clock_mhz",
    "power_w",
    "fan_rpm",
    "fan_pct",
)
MEMORY_KEYS = ("used_bytes", "total_bytes", "swap_used_bytes", "swap_total_bytes")
DRIVE_KEYS = ("mount", "label", "fs", "total_bytes", "used_bytes", "disk_id")
DISK_KEYS = ("id", "model", "temp_c", "life_pct", "written_gb", "read_bps", "write_bps")
ADAPTER_KEYS = ("name", "up_bps", "down_bps")
FAN_KEYS = ("name", "rpm")
SYSTEM_KEYS = ("hostname", "os", "uptime_s", "battery_pct", "on_ac")


def _norm_name(v: Any) -> str:
    return re.sub(r"[^a-z0-9]", "", str(v).lower())


def merge_dicts(parts: Sequence[dict[str, Any] | None], keys: Iterable[str]) -> dict[str, Any]:
    """For each key, the first non-null value in priority order (else null)."""
    parts = [p for p in parts if isinstance(p, dict)]
    return {k: next((p[k] for p in parts if p.get(k) is not None), None) for k in keys}


def merge_lists(
    parts: Sequence[list[dict[str, Any]] | None],
    keys: Iterable[str],
    ident: Callable[[dict[str, Any]], Any],
    union: bool,
) -> list[dict[str, Any]]:
    """Merge lists of items by identity.

    The highest-priority non-empty list decides the items and their order. Matching items
    from lower-priority lists fill its null fields. With ``union=True``, items that only
    lower-priority providers know are appended too.
    """
    keys = tuple(keys)
    lists = [[i for i in p if isinstance(i, dict)] for p in parts if p]
    lists = [lst for lst in lists if lst]
    if not lists:
        return []
    order: list[Any] = []
    groups: dict[Any, list[dict[str, Any]]] = {}
    for rank, lst in enumerate(lists):
        seen: dict[Any, int] = {}
        for pos, item in enumerate(lst):
            ident_key = ident(item)
            if ident_key is None:
                key: Any = ("#", rank, pos)
            else:
                # Two identical GPUs share a name: pair them up by occurrence.
                nth = seen.get(ident_key, 0)
                seen[ident_key] = nth + 1
                key = (ident_key, nth)
            if key not in groups:
                if rank > 0 and not union:
                    continue
                groups[key] = []
                order.append(key)
            groups[key].append(item)
    return [merge_dicts(groups[k], keys) for k in order]


def merge_readings(readings: Sequence[Reading]) -> dict[str, Any]:
    """Merge partial readings (highest priority first) into the schema's sensor sections."""

    def section(name: str) -> list[Any]:
        return [r.get(name) for r in readings]

    networks = [n for n in section("network") if isinstance(n, dict)]
    network = merge_dicts(networks, ("up_bps", "down_bps"))
    network["adapters"] = merge_lists(
        [n.get("adapters") for n in networks], ADAPTER_KEYS, lambda a: a.get("name"), union=True
    )
    return {
        "cpu": merge_dicts(section("cpu"), CPU_KEYS),
        "gpus": merge_lists(
            section("gpus"),
            GPU_KEYS,
            lambda g: _norm_name(g["name"]) if g.get("name") else None,
            union=False,
        ),
        "memory": merge_dicts(section("memory"), MEMORY_KEYS),
        "drives": merge_lists(section("drives"), DRIVE_KEYS, lambda d: d.get("mount"), union=True),
        "disks": merge_lists(section("disks"), DISK_KEYS, lambda d: d.get("id"), union=True),
        "network": network,
        "fans": merge_lists(
            section("fans"),
            FAN_KEYS,
            lambda f: _norm_name(f["name"]) if f.get("name") else None,
            union=False,
        ),
        "system": merge_dicts(section("system"), SYSTEM_KEYS),
    }


def approx_fields(readings: Sequence[Reading]) -> set[str]:
    """Merged fields (``"cpu.temp_c"``) whose value came from a provider that only
    approximates them: the first reading with a value for the field decides."""
    out = set()
    for field in ("cpu.temp_c",):
        section, key = field.split(".")
        for r in readings:
            if (r.get(section) or {}).get(key) is not None:
                if field in (r.get("approx") or ()):
                    out.add(field)
                break
    return out


def capabilities_of(snap: dict[str, Any], approx: Iterable[str] = ()) -> list[str]:
    """What this PC can report, derived from the data actually read."""
    caps = []
    if snap["cpu"]["temp_c"] is not None:
        caps.append("cpu_temp")
        if "cpu.temp_c" in approx:
            caps.append("cpu_temp_approx")
    if snap["cpu"]["power_w"] is not None:
        caps.append("cpu_power")
    if snap["gpus"]:
        caps.append("gpu")
    if any(g["temp_c"] is not None for g in snap["gpus"]):
        caps.append("gpu_temp")
    if any(d["life_pct"] is not None for d in snap["disks"]):
        caps.append("disk_health")
    if any(d["temp_c"] is not None for d in snap["disks"]):
        caps.append("disk_temp")
    if snap["fans"]:
        caps.append("fans")
    if snap["system"]["battery_pct"] is not None:
        caps.append("battery")
    return caps


class SnapshotBuilder:
    """Reads every provider (highest priority first) and produces v1 snapshots."""

    def __init__(self, providers: Sequence[SensorProvider], extra_warnings: Sequence[str] = ()):
        self.providers = list(providers)
        self.extra_warnings = list(extra_warnings)
        self._failing: set[str] = set()

    def build(self) -> dict[str, Any]:
        readings: list[Reading] = []
        warnings: list[str] = list(self.extra_warnings)
        for p in self.providers:
            try:
                reading = p.read()
                readings.append(reading if isinstance(reading, dict) else {})
                self._failing.discard(p.name)
            except Exception:
                if p.name not in self._failing:
                    log.exception("Provider %s failed to read", p.name)
                    self._failing.add(p.name)
                readings.append({})
            try:
                warnings.extend(p.warnings())
            except Exception:
                log.debug("Provider %s warnings() failed", p.name, exc_info=True)

        snap: dict[str, Any] = {"type": "stats", "v": SCHEMA_VERSION, "ts": int(time.time() * 1000)}
        snap.update(merge_readings(readings))
        snap["capabilities"] = capabilities_of(snap, approx_fields(readings))
        snap["warnings"] = list(dict.fromkeys(w for w in warnings if w))
        return snap


def info_from(
    snap: dict[str, Any], *, name: str | None, interval_ms: int, demo: bool, pin_required: bool
) -> dict[str, Any]:
    """The static ``info`` message (``/api/info`` and first WebSocket message)."""
    system = snap["system"]
    return {
        "type": "info",
        "v": SCHEMA_VERSION,
        "agent_version": __version__,
        "name": name or system["hostname"],
        "hostname": system["hostname"],
        "os": system["os"],
        "cpu_name": snap["cpu"]["name"],
        "gpu_names": [g["name"] for g in snap["gpus"]],
        "drives": [
            {k: d[k] for k in ("mount", "label", "fs", "total_bytes", "disk_id")}
            for d in snap["drives"]
        ],
        "disks": [{"id": d["id"], "model": d["model"]} for d in snap["disks"]],
        "capabilities": snap["capabilities"],
        "warnings": snap["warnings"],
        "interval_ms": interval_ms,
        "demo": demo,
        "pin": pin_required,
    }


class Sampler:
    """Builds a snapshot every interval on a background thread.

    Sensor reads (LibreHardwareMonitor in particular) can be slow, so they never run on
    the asyncio loop that serves clients. ``on_snapshot`` is called from this thread.
    """

    def __init__(
        self,
        builder: SnapshotBuilder,
        interval_ms: int,
        on_snapshot: Callable[[dict[str, Any]], None],
    ):
        self.builder = builder
        self.interval_ms = clamp_interval(interval_ms)
        self.on_snapshot = on_snapshot
        self._wake = threading.Event()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, name="pcpulse-sampler", daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self, timeout: float = 5.0) -> None:
        self._stop.set()
        self._wake.set()
        if self._thread.is_alive():
            self._thread.join(timeout)

    def set_interval(self, ms: int | float) -> int:
        self.interval_ms = clamp_interval(ms)
        self._wake.set()  # re-plan the next tick right away
        return self.interval_ms

    def _run(self) -> None:
        next_tick = time.monotonic()
        while not self._stop.is_set():
            now = time.monotonic()
            if now >= next_tick:
                try:
                    self.on_snapshot(self.builder.build())
                except Exception:
                    log.exception("Building or publishing a snapshot failed")
                next_tick += self.interval_ms / 1000
                if next_tick < now:  # fell behind (slow sensor, PC woke from sleep)
                    next_tick = now + self.interval_ms / 1000
            self._wake.wait(max(0.0, next_tick - time.monotonic()))
            if self._wake.is_set():
                self._wake.clear()
                next_tick = min(next_tick, time.monotonic() + self.interval_ms / 1000)
