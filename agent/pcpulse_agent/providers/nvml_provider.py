"""NVIDIA GPUs via NVML (``nvidia-ml-py``). Works without admin rights, on Windows and Linux.

Used as a fallback: LibreHardwareMonitor has priority, and NVML fills whatever it lacks
(or everything, when LHM isn't available).
"""

from __future__ import annotations

import contextlib
import logging
from collections.abc import Callable
from typing import Any

from .base import ProviderUnavailable, Reading, SensorProvider

log = logging.getLogger(__name__)


class NvmlProvider(SensorProvider):
    name = "nvml"

    def __init__(self, nvml: Any = None) -> None:
        self._nvml = nvml  # injectable for tests; defaults to the pynvml module
        self._handles: list[Any] = []

    def open(self) -> None:
        if self._nvml is None:
            try:
                import pynvml
            except ImportError as exc:
                raise ProviderUnavailable("nvidia-ml-py is not installed", warn=False) from exc
            self._nvml = pynvml
        nv = self._nvml
        try:
            nv.nvmlInit()
        except Exception as exc:  # NVMLError_LibraryNotFound, driver not loaded...
            raise ProviderUnavailable(f"NVML unavailable: {exc}", warn=False) from exc
        count = nv.nvmlDeviceGetCount()
        if count == 0:
            nv.nvmlShutdown()
            raise ProviderUnavailable("No NVIDIA GPU", warn=False)
        self._handles = [nv.nvmlDeviceGetHandleByIndex(i) for i in range(count)]

    def read(self) -> Reading:
        return {"gpus": [self._gpu(h) for h in self._handles]}

    def _gpu(self, h: Any) -> dict[str, Any]:
        nv = self._nvml

        def get(fn: Callable[[], Any]) -> Any:
            try:
                return fn()
            except Exception:  # NVMLError_NotSupported etc.: this field is null
                return None

        name = get(lambda: nv.nvmlDeviceGetName(h))
        if isinstance(name, bytes):
            name = name.decode(errors="replace")
        util = get(lambda: nv.nvmlDeviceGetUtilizationRates(h))
        mem = get(lambda: nv.nvmlDeviceGetMemoryInfo(h))
        power_mw = get(lambda: nv.nvmlDeviceGetPowerUsage(h))
        return {
            "name": name,
            "load_pct": None if util is None else float(util.gpu),
            "temp_c": get(lambda: float(nv.nvmlDeviceGetTemperature(h, nv.NVML_TEMPERATURE_GPU))),
            "hotspot_c": None,  # not exposed by NVML
            "vram_used_mb": None if mem is None else round(mem.used / 2**20),
            "vram_total_mb": None if mem is None else round(mem.total / 2**20),
            "clock_mhz": get(lambda: int(nv.nvmlDeviceGetClockInfo(h, nv.NVML_CLOCK_GRAPHICS))),
            "power_w": None if power_mw is None else round(power_mw / 1000, 1),
            "fan_rpm": get(lambda: self._fan_rpm(h)),
            "fan_pct": get(lambda: int(nv.nvmlDeviceGetFanSpeed(h))),
        }

    def _fan_rpm(self, h: Any) -> int | None:
        fn = getattr(self._nvml, "nvmlDeviceGetFanSpeedRPM", None)  # newer drivers only
        if fn is None:
            return None
        v = fn(h, 0)
        return int(getattr(v, "speed", v))

    def close(self) -> None:
        if self._handles:
            with contextlib.suppress(Exception):
                self._nvml.nvmlShutdown()
            self._handles = []
