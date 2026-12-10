"""Synthetic, smoothly changing data for ``--demo`` (works on any machine)."""

from __future__ import annotations

import math
import random
import time
from collections.abc import Callable
from typing import Any

from .base import Reading, SensorProvider

GB = 1024**3


class _Wave:
    """Smooth pseudo-random signal in [0, 1]: a sum of slow sines with random phases."""

    def __init__(self, rng: random.Random, speed: float = 1.0) -> None:
        self._parts = [
            (rng.uniform(0.02, 0.12) * speed, rng.uniform(0, math.tau), rng.uniform(0.3, 1.0))
            for _ in range(3)
        ]
        self._norm = sum(a for _, _, a in self._parts)

    def __call__(self, t: float) -> float:
        s = sum(a * math.sin(f * math.tau * t + p) for f, p, a in self._parts)
        return 0.5 + 0.5 * s / self._norm


class DemoProvider(SensorProvider):
    name = "demo"

    CORES = 8

    def __init__(self, seed: int | None = None, clock: Callable[[], float] = time.monotonic):
        rng = random.Random(seed)
        self._clock = clock
        self._t0 = clock()
        self._boot = time.time() - rng.uniform(3_600, 400_000)
        self._w = {k: _Wave(rng) for k in ("cpu", "gpu", "mem", "net_up", "net_down", "disk")}
        self._w["disk_w"] = _Wave(rng, speed=2)
        self._cores = [_Wave(rng, speed=2.5) for _ in range(self.CORES)]
        self._gpu_heat = 45.0
        self._cpu_heat = 45.0
        self._written = 18_234.0

    def read(self) -> Reading:
        t = self._clock() - self._t0
        w = self._w
        cpu_load = 8 + 80 * w["cpu"](t) ** 1.5
        per_core = [min(100.0, max(0.0, cpu_load * (0.5 + c(t)))) for c in self._cores]
        # Temperatures follow load with thermal lag.
        self._cpu_heat += (38 + 0.55 * cpu_load - self._cpu_heat) * 0.15
        gpu_load = 100 * w["gpu"](t) ** 1.2
        self._gpu_heat += (34 + 0.5 * gpu_load - self._gpu_heat) * 0.1
        cpu_temp = self._cpu_heat
        gpu_temp = self._gpu_heat
        write_bps = 200_000_000 * w["disk_w"](t) ** 6
        self._written += write_bps / 1e9

        mem_total = 32 * GB
        return {
            "cpu": {
                "name": "Demo CPU 8-Core @ 4.4 GHz",
                "load_pct": round(cpu_load, 1),
                "per_core_load_pct": [round(x, 1) for x in per_core],
                "temp_c": round(cpu_temp, 1),
                "per_core_temp_c": [round(cpu_temp - 3 + 0.06 * x, 1) for x in per_core],
                "clock_mhz": round(3600 + 9 * cpu_load),
                "power_w": round(25 + 1.1 * cpu_load, 1),
            },
            "gpus": [
                {
                    "name": "Demo GPU 8 GB",
                    "load_pct": round(gpu_load, 1),
                    "temp_c": round(gpu_temp, 1),
                    "hotspot_c": round(gpu_temp + 11 + 0.05 * gpu_load, 1),
                    "vram_used_mb": round(1200 + 55 * gpu_load),
                    "vram_total_mb": 8192,
                    "clock_mhz": round(300 + 16 * gpu_load) if gpu_load > 3 else 210,
                    "power_w": round(15 + 2.0 * gpu_load, 1),
                    "fan_rpm": round(0 if gpu_temp < 50 else 900 + 30 * (gpu_temp - 50)),
                    "fan_pct": round(0 if gpu_temp < 50 else 30 + 1.4 * (gpu_temp - 50)),
                }
            ],
            "memory": {
                "used_bytes": int(mem_total * (0.35 + 0.3 * w["mem"](t))),
                "total_bytes": mem_total,
                "swap_used_bytes": int(0.2 * GB),
                "swap_total_bytes": 4 * GB,
            },
            "drives": [
                self._drive("C:\\", "System", 1000, 612, "disk0"),
                self._drive("D:\\", "Games", 2000, 1840, "disk1"),
                self._drive("E:\\", "Backup", 4000, 1210, "disk2"),
            ],
            "disks": [
                {
                    "id": "disk0",
                    "model": "Demo NVMe SSD 1TB",
                    "temp_c": round(38 + 8 * w["disk"](t), 1),
                    "life_pct": 97,
                    "written_gb": round(self._written),
                    "read_bps": round(80_000_000 * w["disk"](t) ** 5),
                    "write_bps": round(write_bps),
                },
                {
                    "id": "disk1",
                    "model": "Demo SATA SSD 2TB",
                    "temp_c": round(33 + 4 * w["disk"](t + 40), 1),
                    "life_pct": 88,
                    "written_gb": 52_110,
                    "read_bps": round(30_000_000 * w["disk"](t + 20) ** 8),
                    "write_bps": 0,
                },
                {
                    "id": "disk2",
                    "model": "Demo HDD 4TB",
                    "temp_c": 36.0,
                    "life_pct": None,
                    "written_gb": None,
                    "read_bps": 0,
                    "write_bps": round(5_000_000 * w["disk_w"](t + 7) ** 10),
                },
            ],
            "network": self._network(t),
            "fans": [
                {"name": "CPU Fan", "rpm": round(700 + 12 * cpu_load)},
                {"name": "Case Fan 1", "rpm": 850},
                {"name": "Case Fan 2", "rpm": round(800 + 4 * gpu_load)},
            ],
            "system": {
                "hostname": "DEMO-PC",
                "os": "Windows 11 Pro 24H2",
                "uptime_s": int(time.time() - self._boot),
                "battery_pct": None,
                "on_ac": None,
            },
        }

    @staticmethod
    def _drive(mount: str, label: str, total_gb: int, used_gb: int, disk: str) -> dict[str, Any]:
        return {
            "mount": mount,
            "label": label,
            "fs": "NTFS",
            "total_bytes": total_gb * 10**9,
            "used_bytes": used_gb * 10**9,
            "disk_id": disk,
        }

    def _network(self, t: float) -> dict[str, Any]:
        down = round(12_000_000 * self._w["net_down"](t) ** 4)
        up = round(1_500_000 * self._w["net_up"](t) ** 4)
        return {
            "up_bps": up,
            "down_bps": down,
            "adapters": [{"name": "Ethernet", "up_bps": up, "down_bps": down}],
        }
