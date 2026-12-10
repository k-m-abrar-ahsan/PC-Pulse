"""Approximate CPU temperature from the ACPI thermal zones, for when LHM can't read the CPU.

LibreHardwareMonitor reads the CPU's own sensor, which needs a kernel driver (PawnIO).
Without it, the firmware's ACPI thermal zones are the only temperature Windows gives
out. They are a motherboard/firmware reading, not the CPU package: often a few degrees
off, updated slowly, and on many desktops missing or stuck. So this provider has the
lowest priority, and it marks its value as approximate (``APPROX_KEY``): the snapshot
then lists the ``cpu_temp_approx`` capability next to ``cpu_temp``.

Sources, first that works: the "Thermal Zone Information" performance counters (no
admin rights needed), then WMI's ``MSAcpi_ThermalZoneTemperature`` (admin only).
"""

from __future__ import annotations

import contextlib
import logging
from collections.abc import Callable, Collection, Mapping
from typing import Any

from .. import platform_info as pi
from .base import ProviderUnavailable, Reading, SensorProvider

log = logging.getLogger(__name__)

#: Reading key listing the fields this provider only approximates (see snapshot.py).
APPROX_KEY = "approx"

#: Readings outside this range (°C) are firmware placeholders, not temperatures.
PLAUSIBLE_C = (10.0, 115.0)

#: Values some firmware reports for a zone it doesn't really measure, in tenths of a
#: kelvin: the 26.9 °C / 27.9 °C defaults found on many boards. A zone showing one is
#: only trusted once its value has changed.
PLACEHOLDER_DK = {3000, 3010}


def kelvin_to_c(tenths_k: float) -> float | None:
    """A thermal-zone value in tenths of a kelvin, as °C; ``None`` when not plausible."""
    c = tenths_k / 10 - 273.15
    return round(c, 1) if PLAUSIBLE_C[0] <= c <= PLAUSIBLE_C[1] else None


def pick_cpu_temp(zones: Mapping[str, float], live: Collection[str] = ()) -> float | None:
    """The CPU temperature from ``{zone: tenths of a kelvin}``.

    ``live`` names the zones whose value has been seen to change; the others are ignored
    while they show a placeholder value. A zone named after the CPU wins; otherwise the
    hottest zone, which on laptops is almost always the one next to the CPU.
    """
    temps = {
        name: c
        for name, v in zones.items()
        if (name in live or round(v) not in PLACEHOLDER_DK) and (c := kelvin_to_c(v)) is not None
    }
    if not temps:
        return None
    cpu_zones = [c for name, c in temps.items() if "CPU" in name.upper()]
    return max(cpu_zones or temps.values())


# --- Windows sources (each returns {zone: tenths of a kelvin}) -------------------------


def _load_clr() -> None:
    import pythonnet

    with contextlib.suppress(RuntimeError):  # a runtime is already loaded (LHM)
        pythonnet.load("netfx")


class _PerfCounterSource:
    """``\\Thermal Zone Information(*)\\High Precision Temperature`` (tenths of a kelvin),
    or ``Temperature`` (whole kelvin) on Windows versions without it."""

    CATEGORY = "Thermal Zone Information"

    def __init__(self) -> None:
        _load_clr()
        from System.Diagnostics import PerformanceCounter, PerformanceCounterCategory

        cat = PerformanceCounterCategory(self.CATEGORY)
        instances = list(cat.GetInstanceNames())
        if not instances:
            raise LookupError("no thermal zones")
        counter, self._scale = "High Precision Temperature", 1
        if not cat.CounterExists(counter):
            counter, self._scale = "Temperature", 10
        self._counters = {
            str(i): PerformanceCounter(self.CATEGORY, counter, i, True) for i in instances
        }

    def read(self) -> dict[str, float]:
        out = {}
        for name, c in self._counters.items():
            with contextlib.suppress(Exception):  # a zone can vanish (e.g. after sleep)
                out[name] = float(c.RawValue) * self._scale
        return out

    def close(self) -> None:
        for c in self._counters.values():
            with contextlib.suppress(Exception):
                c.Dispose()


class _WmiSource:
    """``root\\WMI: MSAcpi_ThermalZoneTemperature.CurrentTemperature`` (tenths of a kelvin)."""

    def __init__(self) -> None:
        _load_clr()
        import clr

        clr.AddReference("System.Management")
        from System.Management import ManagementObjectSearcher

        self._searcher = ManagementObjectSearcher(
            "root\\WMI",
            "SELECT InstanceName, CurrentTemperature FROM MSAcpi_ThermalZoneTemperature",
        )
        if not self.read():
            raise LookupError("no thermal zones")

    def read(self) -> dict[str, float]:
        out = {}
        results = self._searcher.Get()
        try:
            for o in results:
                out[str(o["InstanceName"])] = float(o["CurrentTemperature"])
        finally:
            results.Dispose()
        return out

    def close(self) -> None:
        self._searcher.Dispose()


_SOURCES: tuple[tuple[str, Callable[[], Any]], ...] = (
    ("performance counters", _PerfCounterSource),
    ("WMI", _WmiSource),
)


class ThermalZoneProvider(SensorProvider):
    name = "thermal_zone"

    def __init__(self, source: Any = None) -> None:
        self._source = source  # injectable for tests: anything with read() -> {zone: dK}
        self._first: dict[str, float] = {}
        self._live: set[str] = set()

    def open(self) -> None:
        if self._source is not None:
            return
        if not pi.IS_WINDOWS:
            raise ProviderUnavailable("ACPI thermal zones are read on Windows only", warn=False)
        for label, factory in _SOURCES:
            try:
                self._source = factory()
            except Exception as exc:
                log.debug("Thermal zones via %s unavailable: %s", label, exc)
                continue
            log.info("Thermal zones via %s: %s", label, ", ".join(self._source.read()) or "none")
            return
        raise ProviderUnavailable("No ACPI thermal zones", warn=False)

    def read(self) -> Reading:
        zones = self._source.read()
        for name, v in zones.items():
            if self._first.setdefault(name, v) != v:
                self._live.add(name)
        temp = pick_cpu_temp(zones, self._live)
        if temp is None:
            return {}
        return {"cpu": {"temp_c": temp}, APPROX_KEY: ["cpu.temp_c"]}

    def close(self) -> None:
        if self._source is not None and hasattr(self._source, "close"):
            with contextlib.suppress(Exception):
                self._source.close()
        self._source = None
