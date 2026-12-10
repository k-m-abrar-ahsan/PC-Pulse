"""ACPI thermal-zone fallback: unit conversion, zone choice, placeholders, approx flag."""

from pytest import approx

from pcpulse_agent.providers.thermal_zone_provider import (
    ThermalZoneProvider,
    kelvin_to_c,
    pick_cpu_temp,
)
from pcpulse_agent.snapshot import SnapshotBuilder


def dk(c):
    """°C as tenths of a kelvin, as the thermal zones report it."""
    return round((c + 273.15) * 10)


class Zones:
    def __init__(self, *frames):
        self.frames = list(frames)

    def read(self):
        return self.frames.pop(0) if len(self.frames) > 1 else self.frames[0]


def test_kelvin_conversion_and_plausible_range():
    assert kelvin_to_c(dk(55)) == approx(55, abs=0.15)
    assert kelvin_to_c(2732) is None  # 0 °C
    assert kelvin_to_c(dk(150)) is None
    assert kelvin_to_c(0) is None


def test_cpu_named_zone_wins_else_hottest():
    assert pick_cpu_temp({r"\_TZ.TZ00": dk(60), r"\_TZ.CPUZ": dk(48)}) == approx(48, abs=0.15)
    assert pick_cpu_temp({r"\_TZ.TZ00": dk(41), r"\_TZ.TZ01": dk(52)}) == approx(52, abs=0.15)
    assert pick_cpu_temp({}) is None


def test_placeholder_ignored_until_the_zone_changes():
    assert pick_cpu_temp({"z": 3010}) is None
    assert pick_cpu_temp({"z": 3010}, live={"z"}) == 27.9
    p = ThermalZoneProvider(Zones({"z": 3010}, {"z": 3020}, {"z": 3010}))
    p.open()
    assert p.read() == {}
    assert p.read()["cpu"]["temp_c"] == 28.9
    assert p.read()["cpu"]["temp_c"] == 27.9  # the zone is live now


def test_reading_marks_cpu_temp_approximate():
    p = ThermalZoneProvider(Zones({"z": dk(47)}))
    p.open()
    reading = p.read()
    assert reading["cpu"]["temp_c"] == approx(47, abs=0.15)
    assert reading["approx"] == ["cpu.temp_c"]


def test_snapshot_flags_approx_only_when_it_supplied_the_value():
    class Fixed(ThermalZoneProvider):
        def __init__(self, name, reading):
            super().__init__(source=object())
            self.name, self._reading = name, reading

        def read(self):
            return self._reading

    tz = Fixed("thermal_zone", {"cpu": {"temp_c": 47.0}, "approx": ["cpu.temp_c"]})
    exact = Fixed("lhm", {"cpu": {"temp_c": 61.0}})
    no_temp = Fixed("lhm", {"cpu": {"temp_c": None}})

    snap = SnapshotBuilder([no_temp, tz]).build()
    assert snap["cpu"]["temp_c"] == 47.0
    assert {"cpu_temp", "cpu_temp_approx"} <= set(snap["capabilities"])
    assert "approx" not in snap

    snap = SnapshotBuilder([exact, tz]).build()
    assert snap["cpu"]["temp_c"] == 61.0
    assert "cpu_temp" in snap["capabilities"]
    assert "cpu_temp_approx" not in snap["capabilities"]
