from types import SimpleNamespace

import pytest

from pcpulse_agent.providers.base import ProviderUnavailable
from pcpulse_agent.providers.nvml_provider import NvmlProvider


class NotSupported(Exception):
    pass


class FakeNvml:
    NVML_TEMPERATURE_GPU = 0
    NVML_CLOCK_GRAPHICS = 0

    def __init__(self, count=1, fail_init=False, rpm=True):
        self.count = count
        self.fail_init = fail_init
        self.shutdown = False
        if not rpm:
            self.nvmlDeviceGetFanSpeedRPM = None

    def nvmlInit(self):
        if self.fail_init:
            raise RuntimeError("NVML Shared Library Not Found")

    def nvmlShutdown(self):
        self.shutdown = True

    def nvmlDeviceGetCount(self):
        return self.count

    def nvmlDeviceGetHandleByIndex(self, i):
        return i

    def nvmlDeviceGetName(self, h):
        return b"NVIDIA GeForce RTX 3070" if h == 0 else "NVIDIA GeForce GTX 1050"

    def nvmlDeviceGetUtilizationRates(self, h):
        return SimpleNamespace(gpu=88, memory=40)

    def nvmlDeviceGetTemperature(self, h, sensor):
        return 67

    def nvmlDeviceGetMemoryInfo(self, h):
        return SimpleNamespace(used=6120 * 2**20, total=8192 * 2**20, free=0)

    def nvmlDeviceGetClockInfo(self, h, clock):
        return 1905

    def nvmlDeviceGetPowerUsage(self, h):
        if h == 1:
            raise NotSupported()  # older/mobile GPUs
        return 198_345

    def nvmlDeviceGetFanSpeed(self, h):
        if h == 1:
            raise NotSupported()
        return 55

    def nvmlDeviceGetFanSpeedRPM(self, h, fan):
        return SimpleNamespace(speed=1650)


def test_reads_every_field():
    p = NvmlProvider(FakeNvml())
    p.open()
    assert p.read() == {
        "gpus": [
            {
                "name": "NVIDIA GeForce RTX 3070",
                "load_pct": 88.0,
                "temp_c": 67.0,
                "hotspot_c": None,
                "vram_used_mb": 6120,
                "vram_total_mb": 8192,
                "clock_mhz": 1905,
                "power_w": 198.3,
                "fan_rpm": 1650,
                "fan_pct": 55,
            }
        ]
    }


def test_unsupported_fields_are_null():
    p = NvmlProvider(FakeNvml(count=2, rpm=False))
    p.open()
    second = p.read()["gpus"][1]
    assert second["name"] == "NVIDIA GeForce GTX 1050"
    assert second["power_w"] is None and second["fan_pct"] is None and second["fan_rpm"] is None
    assert second["temp_c"] == 67.0


def test_missing_driver_is_silent():
    with pytest.raises(ProviderUnavailable) as e:
        NvmlProvider(FakeNvml(fail_init=True)).open()
    assert e.value.warn is False


def test_no_devices_is_silent_and_shuts_down():
    nv = FakeNvml(count=0)
    with pytest.raises(ProviderUnavailable) as e:
        NvmlProvider(nv).open()
    assert e.value.warn is False and nv.shutdown


def test_close_shuts_down():
    nv = FakeNvml()
    p = NvmlProvider(nv)
    p.open()
    p.close()
    assert nv.shutdown
