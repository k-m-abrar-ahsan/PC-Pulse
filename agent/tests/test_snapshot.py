import json

import pytest
from schema import assert_valid_snapshot

from pcpulse_agent.config import Config
from pcpulse_agent.providers import DemoProvider, PsutilProvider, SensorProvider
from pcpulse_agent.snapshot import (
    SnapshotBuilder,
    capabilities_of,
    info_from,
    merge_lists,
    merge_readings,
)


class Fake(SensorProvider):
    def __init__(self, name, reading, warnings=()):
        self.name = name
        self._reading = reading
        self._warnings = list(warnings)

    def read(self):
        if isinstance(self._reading, Exception):
            raise self._reading
        return self._reading

    def warnings(self):
        return self._warnings


class Clock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


# --- schema ----------------------------------------------------------------------------


def test_demo_snapshots_match_schema_over_time():
    clock = Clock()
    builder = SnapshotBuilder([DemoProvider(seed=1, clock=clock)])
    for step in range(120):
        clock.t = step * 1.0
        snap = builder.build()
        assert_valid_snapshot(snap)
    assert set(snap["capabilities"]) >= {"cpu_temp", "gpu", "disk_health", "fans"}


def test_demo_values_change_smoothly():
    clock = Clock()
    builder = SnapshotBuilder([DemoProvider(seed=7, clock=clock)])
    prev = builder.build()["cpu"]["load_pct"]
    seen = {prev}
    for step in range(1, 60):
        clock.t = step
        load = builder.build()["cpu"]["load_pct"]
        assert 0 <= load <= 100
        assert abs(load - prev) < 15, "demo data should not jump"
        seen.add(load)
        prev = load
    assert len(seen) > 10, "demo data should actually change"


def test_psutil_snapshot_matches_schema_on_this_machine():
    p = PsutilProvider(Config())
    p.open()
    builder = SnapshotBuilder([p])
    first = builder.build()
    assert_valid_snapshot(first)
    second = builder.build()
    assert_valid_snapshot(second)
    assert second["memory"]["total_bytes"] > 0
    assert 0 <= second["cpu"]["load_pct"] <= 100
    assert second["system"]["hostname"]
    assert second["drives"], "at least one fixed drive"
    # Rates exist from the second sample on.
    assert second["network"]["adapters"] == [] or second["network"]["down_bps"] is not None


def test_snapshot_is_compact_json():
    snap = SnapshotBuilder([DemoProvider(seed=3)]).build()
    text = json.dumps(snap, separators=(",", ":"))
    assert len(text.encode()) < 5 * 1024, "PRD: under 5 KB per snapshot"


# --- null handling with mocked providers -----------------------------------------------


def test_no_providers_gives_all_nulls_not_errors():
    snap = SnapshotBuilder([]).build()
    assert_valid_snapshot(snap)
    assert all(v is None for v in snap["cpu"].values())
    assert snap["gpus"] == [] and snap["drives"] == [] and snap["fans"] == []
    assert snap["network"] == {"up_bps": None, "down_bps": None, "adapters": []}
    assert snap["capabilities"] == []


def test_failing_provider_is_skipped_and_others_still_report():
    bad = Fake("lhm", RuntimeError("sensor exploded"))
    good = Fake("psutil", {"cpu": {"load_pct": 12.5}, "memory": {"total_bytes": 8}})
    snap = SnapshotBuilder([bad, good]).build()
    assert_valid_snapshot(snap)
    assert snap["cpu"]["load_pct"] == 12.5
    assert snap["cpu"]["temp_c"] is None
    assert snap["memory"]["total_bytes"] == 8


def test_garbage_reading_is_tolerated():
    snap = SnapshotBuilder([Fake("x", None), Fake("y", {"cpu": None, "gpus": [None, 3]})]).build()
    assert_valid_snapshot(snap)
    assert snap["gpus"] == []


def test_unknown_keys_are_dropped_and_missing_keys_are_null():
    snap = SnapshotBuilder(
        [Fake("p", {"cpu": {"load_pct": 1, "secret": "x"}, "gpus": [{"name": "G"}]})]
    ).build()
    assert_valid_snapshot(snap)
    assert "secret" not in snap["cpu"]
    assert snap["gpus"][0]["temp_c"] is None and snap["gpus"][0]["name"] == "G"


def test_warnings_are_merged_and_deduplicated():
    builder = SnapshotBuilder(
        [Fake("a", {}, ["Not running as admin"]), Fake("b", {}, ["Not running as admin", "x"])],
        extra_warnings=["NVML not found"],
    )
    assert builder.build()["warnings"] == ["NVML not found", "Not running as admin", "x"]


# --- merge priority --------------------------------------------------------------------


def test_higher_priority_wins_and_lower_fills_nulls():
    lhm = {"cpu": {"temp_c": 61.2, "load_pct": None, "clock_mhz": 4450}}
    ps = {"cpu": {"temp_c": 40.0, "load_pct": 37.5, "clock_mhz": 3700, "name": "CPU"}}
    cpu = merge_readings([lhm, ps])["cpu"]
    assert cpu["temp_c"] == 61.2
    assert cpu["clock_mhz"] == 4450
    assert cpu["load_pct"] == 37.5
    assert cpu["name"] == "CPU"


def test_gpus_matched_by_name_and_not_duplicated():
    lhm = {"gpus": [{"name": "NVIDIA GeForce RTX 3070", "temp_c": 67, "fan_rpm": None}]}
    nvml = {
        "gpus": [
            {"name": "NVIDIA GeForce RTX 3070", "temp_c": 66, "fan_rpm": 1650},
            {"name": "Other GPU", "temp_c": 50},
        ]
    }
    gpus = merge_readings([lhm, nvml])["gpus"]
    assert len(gpus) == 1
    assert gpus[0]["temp_c"] == 67 and gpus[0]["fan_rpm"] == 1650


def test_two_identical_gpus_stay_separate():
    lhm = {"gpus": [{"name": "RTX 3070", "temp_c": 60}, {"name": "RTX 3070", "temp_c": 70}]}
    nvml = {"gpus": [{"name": "RTX 3070", "power_w": 100}, {"name": "RTX 3070", "power_w": 200}]}
    gpus = merge_readings([lhm, nvml])["gpus"]
    assert [(g["temp_c"], g["power_w"]) for g in gpus] == [(60, 100), (70, 200)]


def test_nvml_fills_in_when_lhm_has_no_gpus():
    gpus = merge_readings([{"gpus": []}, {"gpus": [{"name": "RTX", "load_pct": 5}]}])["gpus"]
    assert gpus[0]["load_pct"] == 5


def test_disks_union_by_id():
    lhm = {"disks": [{"id": "disk0", "model": "Samsung", "temp_c": 44, "life_pct": 97}]}
    ps = {
        "disks": [
            {"id": "disk0", "read_bps": 10, "write_bps": 20},
            {"id": "disk1", "read_bps": 1, "write_bps": 2},
        ]
    }
    disks = merge_readings([lhm, ps])["disks"]
    assert disks[0] == {
        "id": "disk0",
        "model": "Samsung",
        "temp_c": 44,
        "life_pct": 97,
        "written_gb": None,
        "read_bps": 10,
        "write_bps": 20,
    }
    assert disks[1]["id"] == "disk1" and disks[1]["model"] is None


def test_merge_lists_ignores_empty_inputs():
    assert merge_lists([None, [], None], ("name",), lambda i: i.get("name"), union=True) == []


def test_capabilities_follow_data():
    snap = merge_readings(
        [
            {
                "cpu": {"temp_c": 50},
                "fans": [{"name": "F", "rpm": 1}],
                "disks": [{"id": "d", "life_pct": 90}],
            }
        ]
    )
    assert capabilities_of(snap) == ["cpu_temp", "disk_health", "fans"]


def test_info_message():
    snap = SnapshotBuilder([DemoProvider(seed=2)]).build()
    info = info_from(snap, name=None, interval_ms=1000, demo=True, pin_required=True)
    assert info["type"] == "info" and info["v"] == 1
    assert info["name"] == "DEMO-PC"
    assert info["gpu_names"] == ["Demo GPU 8 GB"]
    assert info["drives"][0]["mount"] == "C:\\"
    assert info["capabilities"] == snap["capabilities"]
    named = info_from(snap, name="Desk PC", interval_ms=500, demo=False, pin_required=False)
    assert named["name"] == "Desk PC" and named["interval_ms"] == 500 and named["pin"] is False


@pytest.mark.parametrize("seed", [0, 1, 2])
def test_demo_gpu_fan_and_temps_are_plausible(seed):
    clock = Clock()
    builder = SnapshotBuilder([DemoProvider(seed=seed, clock=clock)])
    for step in range(300):
        clock.t = step
        snap = builder.build()
        assert 20 < snap["cpu"]["temp_c"] < 100
        g = snap["gpus"][0]
        assert 20 < g["temp_c"] < g["hotspot_c"] < 110
        assert 0 <= g["vram_used_mb"] <= g["vram_total_mb"]
