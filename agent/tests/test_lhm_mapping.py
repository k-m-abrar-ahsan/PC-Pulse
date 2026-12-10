"""LHM sensor tree -> schema mapping, using sensor names LibreHardwareMonitor really reports."""

import sys

import pytest
from schema import assert_valid_snapshot

from pcpulse_agent.providers.lhm_provider import (
    WARN_NOT_ADMIN,
    WARN_PAWNIO,
    Hw,
    LhmProvider,
    Sensor,
    find_lib_dir,
    map_hardware,
    storage_ids,
)
from pcpulse_agent.snapshot import merge_readings


def S(t, n, v):
    return Sensor(t, n, v)


INTEL_CPU = Hw(
    "Cpu",
    "Intel Core i7-12700K",
    "/intelcpu/0",
    [
        S("Load", "CPU Total", 23.7),
        S("Temperature", "CPU Core #1", 55.0),
        S("Temperature", "CPU Core #2", 58.5),
        S("Temperature", "CPU Core #10", 51.0),
        S("Temperature", "CPU Core #1 Distance to TjMax", 45.0),
        S("Temperature", "Core Max", 58.5),
        S("Temperature", "CPU Package", 61.2),
        S("Clock", "Bus Speed", 100.0),
        S("Clock", "CPU Core #1", 4700.0),
        S("Clock", "CPU Core #2", 4500.0),
        S("Power", "CPU Package", 72.43),
        S("Power", "CPU Cores", 60.0),
    ],
)

AMD_CPU = Hw(
    "Cpu",
    "AMD Ryzen 7 5800X",
    "/amdcpu/0",
    [
        S("Temperature", "Core (Tctl/Tdie)", 64.9),
        S("Temperature", "CCD1 (Tdie)", 60.0),
        S("Clock", "Core #1", 4450.0),
        S("Clock", "Core #2", 4300.0),
        S("Power", "Package", 88.0),
    ],
)

NVIDIA = Hw(
    "GpuNvidia",
    "NVIDIA GeForce RTX 3070",
    "/gpu-nvidia/0",
    [
        S("Temperature", "GPU Core", 67.0),
        S("Temperature", "GPU Hot Spot", 79.5),
        S("Load", "GPU Core", 88.0),
        S("Load", "GPU Memory Controller", 40.0),
        S("Clock", "GPU Core", 1905.0),
        S("Clock", "GPU Memory", 7000.0),
        S("Power", "GPU Package", 198.3),
        S("Fan", "GPU Fan 1", 1650.0),
        S("Fan", "GPU Fan 2", 1640.0),
        S("Control", "GPU Fan 1", 55.0),
        S("SmallData", "GPU Memory Used", 6120.0),
        S("SmallData", "GPU Memory Total", 8192.0),
    ],
)

# As reported on an i5-1135G7 laptop without admin rights.
IRIS_XE = Hw(
    "GpuIntel",
    "Intel(R) Iris(R) Xe Graphics",
    "/gpu-intel-integrated/x",
    [
        S("Power", "GPU Power", 0.0),
        S("SmallData", "D3D Shared Memory Total", 5989.75),
        S("SmallData", "D3D Shared Memory Free", None),
        S("SmallData", "D3D Shared Memory Used", 617.76),
        S("Load", "D3D 3D", 2.78),
    ],
)
NON_ADMIN_CPU = Hw(
    "Cpu",
    "11th Gen Intel Core i5-1135G7",
    "/intelcpu/0",
    [
        S("Load", "CPU Total", 23.75),
        S("Temperature", "Core Max", None),
        S("Temperature", "CPU Core #1", None),
        S("Temperature", "CPU Package", None),
        S("Clock", "CPU Core #1", None),
        S("Power", "CPU Package", 0.0),
    ],
)

NVME = Hw(
    "Storage",
    "Samsung SSD 980 PRO 1TB",
    "/nvme/1",
    [
        S("Temperature", "Composite Temperature", 44.0),
        S("Temperature", "Temperature #2", 50.0),
        S("Level", "Available Spare", 100.0),
        S("Level", "Percentage Used", 3.0),
        S("Data", "Data Written", 18234.4),
        S("Throughput", "Read Rate", 1048576.0),
    ],
)
SATA = Hw(
    "Storage",
    "CT1000MX500SSD1",
    "/hdd/0",
    [
        S("Temperature", "Temperature", 36.0),
        S("Level", "Remaining Life", 88.0),
        S("Data", "Total Bytes Written", 52110.0),
    ],
)
HDD = Hw("Storage", "WDC WD40EZRZ-00GXCB0", "/hdd/2", [S("Temperature", "Temperature", 35.0)])

BOARD = Hw(
    "Motherboard",
    "ASUS PRIME B550-PLUS",
    "/motherboard",
    sub=[
        Hw(
            "SuperIO",
            "Nuvoton NCT6798D",
            "/lpc/nct6798d/0",
            [
                S("Fan", "Fan #1", 1100.0),
                S("Fan", "Fan #2", 0.0),
                S("Fan", "Fan #3", None),
                S("Temperature", "Temperature #1", 40.0),
            ],
        ),
    ],
)


def test_intel_cpu():
    cpu = map_hardware([INTEL_CPU])["cpu"]
    assert cpu == {
        "name": "Intel Core i7-12700K",
        "temp_c": 61.2,
        "per_core_temp_c": [55.0, 58.5, 51.0],  # numeric order, no "Distance to TjMax"
        "clock_mhz": 4700,  # fastest core, bus speed ignored
        "power_w": 72.4,
    }


def test_amd_cpu_uses_tctl_and_ccds():
    cpu = map_hardware([AMD_CPU])["cpu"]
    assert cpu["temp_c"] == 64.9
    assert cpu["per_core_temp_c"] == [60.0]
    assert cpu["clock_mhz"] == 4450
    assert cpu["power_w"] == 88.0


def test_cpu_without_admin_is_all_null():
    cpu = map_hardware([NON_ADMIN_CPU])["cpu"]
    assert cpu["temp_c"] is None and cpu["per_core_temp_c"] is None
    assert cpu["clock_mhz"] is None
    assert cpu["power_w"] is None, "0 W means no access, not a reading"


def test_cpu_temp_falls_back_to_hottest_core():
    cpu = Hw(
        "Cpu",
        "X",
        sensors=[S("Temperature", "CPU Core #1", 50), S("Temperature", "CPU Core #2", 57)],
    )
    assert map_hardware([cpu])["cpu"]["temp_c"] == 57


def test_nvidia_gpu():
    assert map_hardware([NVIDIA])["gpus"] == [
        {
            "name": "NVIDIA GeForce RTX 3070",
            "load_pct": 88.0,
            "temp_c": 67.0,
            "hotspot_c": 79.5,
            "vram_used_mb": 6120,
            "vram_total_mb": 8192,
            "clock_mhz": 1905,
            "power_w": 198.3,
            "fan_rpm": 1650,
            "fan_pct": 55,
        }
    ]


def test_intel_igpu_uses_d3d_load_and_shared_memory():
    g = map_hardware([IRIS_XE])["gpus"][0]
    assert g["load_pct"] == 2.8
    assert (g["vram_used_mb"], g["vram_total_mb"]) == (618, 5990)
    assert g["power_w"] is None and g["temp_c"] is None


def test_every_gpu_is_listed():
    gpus = map_hardware([INTEL_CPU, IRIS_XE, NVIDIA])["gpus"]
    assert [g["name"] for g in gpus] == ["Intel(R) Iris(R) Xe Graphics", "NVIDIA GeForce RTX 3070"]


def test_storage_health_and_ids_from_windows_disk_list():
    numbers = {0: "CT1000MX500SSD1", 1: "Samsung SSD 980 PRO 1TB", 2: "WDC WD40EZRZ-00GXCB0"}
    disks = map_hardware([NVME, SATA, HDD], numbers)["disks"]
    assert disks == [
        {
            "id": "disk1",
            "model": "Samsung SSD 980 PRO 1TB",
            "temp_c": 44.0,
            "life_pct": 97,
            "written_gb": 18234,
        },
        {
            "id": "disk0",
            "model": "CT1000MX500SSD1",
            "temp_c": 36.0,
            "life_pct": 88,
            "written_gb": 52110,
        },
        {
            "id": "disk2",
            "model": "WDC WD40EZRZ-00GXCB0",
            "temp_c": 35.0,
            "life_pct": None,
            "written_gb": None,
        },
    ]


def test_disks_lhm_cannot_see_still_get_a_model():
    disks = map_hardware([NVME], {0: "SanDisk USB", 1: "Samsung SSD 980 PRO 1TB"})["disks"]
    assert [(d["id"], d["model"]) for d in disks] == [
        ("disk1", "Samsung SSD 980 PRO 1TB"),
        ("disk0", "SanDisk USB"),
    ]


def test_identical_disks_are_paired_in_order():
    a = Hw("Storage", "Same SSD", "/nvme/7")
    b = Hw("Storage", "Same SSD", "/nvme/8")
    assert storage_ids([a, b], {3: "Same SSD", 5: "Same SSD"}) == ["disk3", "disk5"]


def test_storage_id_falls_back_to_lhm_identifier():
    assert storage_ids([Hw("Storage", "Unknown", "/hdd/4"), Hw("Storage", "?", "weird")], {}) == [
        "disk4",
        None,
    ]


def test_motherboard_fans_from_superio():
    fans = map_hardware([BOARD])["fans"]
    assert fans == [{"name": "Fan #1", "rpm": 1100}, {"name": "Fan #2", "rpm": 0}]


def test_lhm_merges_with_psutil_into_valid_snapshot():
    lhm = map_hardware([INTEL_CPU, NVIDIA, NVME, BOARD], {1: "Samsung SSD 980 PRO 1TB"})
    ps = {
        "cpu": {"name": "registry name", "load_pct": 30.0, "clock_mhz": 3600},
        "disks": [{"id": "disk1", "model": None, "read_bps": 10, "write_bps": 20}],
    }
    merged = merge_readings([lhm, ps])
    assert merged["cpu"]["load_pct"] == 30.0  # from psutil
    assert merged["cpu"]["clock_mhz"] == 4700  # LHM wins
    assert merged["disks"][0]["life_pct"] == 97 and merged["disks"][0]["read_bps"] == 10
    snap = {
        "type": "stats",
        "v": 1,
        "ts": 1765347000123,
        **merged,
        "capabilities": [],
        "warnings": [],
    }
    assert_valid_snapshot(snap)


class _FakeLhm(LhmProvider):
    def __init__(self, trees, admin):
        super().__init__()
        self._trees = iter(trees)
        self._admin = admin

    def read_tree(self):
        return next(self._trees)


def test_warning_without_admin():
    p = _FakeLhm([[NON_ADMIN_CPU]], admin=False)
    p.read()
    assert p.warnings() == [WARN_NOT_ADMIN]


def test_pawnio_warning_only_after_grace_period():
    p = _FakeLhm([[NON_ADMIN_CPU]] * 5, admin=True)
    p.read()
    assert p.warnings() == []
    p.read()
    p.read()
    assert p.warnings() == [WARN_PAWNIO]


def test_no_pawnio_warning_when_temperature_works():
    p = _FakeLhm([[INTEL_CPU]] * 5, admin=True)
    for _ in range(4):
        p.read()
    assert p.warnings() == []


def test_fan_headers_that_never_spun_are_hidden():
    spinning = Hw(
        "Motherboard",
        "B",
        sub=[Hw("SuperIO", "S", sensors=[S("Fan", "Fan #1", 900.0), S("Fan", "Fan #2", 0.0)])],
    )
    stopped = Hw(
        "Motherboard",
        "B",
        sub=[Hw("SuperIO", "S", sensors=[S("Fan", "Fan #1", 0.0), S("Fan", "Fan #2", 0.0)])],
    )
    p = _FakeLhm([[spinning], [stopped]], admin=True)
    assert [f["name"] for f in p.read()["fans"]] == ["Fan #1"]
    # A fan that stops (zero-RPM mode) stays listed, showing 0.
    assert p.read()["fans"] == [{"name": "Fan #1", "rpm": 0}]


@pytest.mark.skipif(
    sys.platform != "win32" or find_lib_dir() is None,
    reason="needs Windows and agent/lib (scripts/fetch_lhm.py)",
)
def test_real_lhm_loads_and_reads():
    p = LhmProvider()
    p.open()
    try:
        reading = p.read()
        assert reading["cpu"]["name"]
        assert isinstance(reading["gpus"], list)
    finally:
        p.close()
