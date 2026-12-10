"""A strict checker for the v1 snapshot schema (docs/PRD.md, "Snapshot schema")."""

from __future__ import annotations

from typing import Any

NUM = (int, float)
OPT_NUM = (int, float, type(None))
OPT_STR = (str, type(None))
OPT_INT = (int, type(None))
OPT_BOOL = (bool, type(None))
OPT_LIST = (list, type(None))

SECTIONS: dict[str, dict[str, tuple[type, ...]]] = {
    "cpu": {
        "name": OPT_STR,
        "load_pct": OPT_NUM,
        "per_core_load_pct": OPT_LIST,
        "temp_c": OPT_NUM,
        "per_core_temp_c": OPT_LIST,
        "clock_mhz": OPT_NUM,
        "power_w": OPT_NUM,
    },
    "memory": {
        "used_bytes": OPT_INT,
        "total_bytes": OPT_INT,
        "swap_used_bytes": OPT_INT,
        "swap_total_bytes": OPT_INT,
    },
    "system": {
        "hostname": OPT_STR,
        "os": OPT_STR,
        "uptime_s": OPT_INT,
        "battery_pct": OPT_NUM,
        "on_ac": OPT_BOOL,
    },
}
ITEMS: dict[str, dict[str, tuple[type, ...]]] = {
    "gpus": {
        "name": OPT_STR,
        "load_pct": OPT_NUM,
        "temp_c": OPT_NUM,
        "hotspot_c": OPT_NUM,
        "vram_used_mb": OPT_NUM,
        "vram_total_mb": OPT_NUM,
        "clock_mhz": OPT_NUM,
        "power_w": OPT_NUM,
        "fan_rpm": OPT_NUM,
        "fan_pct": OPT_NUM,
    },
    "drives": {
        "mount": (str,),
        "label": OPT_STR,
        "fs": OPT_STR,
        "total_bytes": OPT_INT,
        "used_bytes": OPT_INT,
        "disk_id": OPT_STR,
    },
    "disks": {
        "id": (str,),
        "model": OPT_STR,
        "temp_c": OPT_NUM,
        "life_pct": OPT_NUM,
        "written_gb": OPT_NUM,
        "read_bps": OPT_NUM,
        "write_bps": OPT_NUM,
    },
    "fans": {"name": OPT_STR, "rpm": OPT_NUM},
}
ADAPTER = {"name": (str,), "up_bps": OPT_NUM, "down_bps": OPT_NUM}
TOP_KEYS = {
    "type",
    "v",
    "ts",
    "cpu",
    "gpus",
    "memory",
    "drives",
    "disks",
    "network",
    "fans",
    "system",
    "capabilities",
    "warnings",
}


def _check_obj(obj: Any, spec: dict[str, tuple[type, ...]], where: str) -> None:
    assert isinstance(obj, dict), f"{where} is not an object"
    assert set(obj) == set(spec), f"{where} keys {sorted(obj)} != {sorted(spec)}"
    for k, types in spec.items():
        v = obj[k]
        # bool is an int subclass: never accept it where a number is expected.
        assert isinstance(v, types) and not (isinstance(v, bool) and bool not in types), (
            f"{where}.{k} = {v!r} is not {types}"
        )


def assert_valid_snapshot(snap: dict[str, Any]) -> None:
    assert set(snap) == TOP_KEYS, f"top-level keys: {sorted(set(snap) ^ TOP_KEYS)}"
    assert snap["type"] == "stats"
    assert snap["v"] == 1
    assert isinstance(snap["ts"], int) and snap["ts"] > 1_600_000_000_000
    for name, spec in SECTIONS.items():
        _check_obj(snap[name], spec, name)
    for name, spec in ITEMS.items():
        assert isinstance(snap[name], list), f"{name} is not a list"
        for i, item in enumerate(snap[name]):
            _check_obj(item, spec, f"{name}[{i}]")
    net = snap["network"]
    _check_obj(
        {k: v for k, v in net.items() if k != "adapters"},
        {"up_bps": OPT_NUM, "down_bps": OPT_NUM},
        "network",
    )
    assert isinstance(net.get("adapters"), list)
    for i, a in enumerate(net["adapters"]):
        _check_obj(a, ADAPTER, f"network.adapters[{i}]")
    for key in ("per_core_load_pct", "per_core_temp_c"):
        vals = snap["cpu"][key]
        assert vals is None or all(isinstance(x, NUM) for x in vals), key
    assert all(isinstance(c, str) for c in snap["capabilities"])
    assert all(isinstance(w, str) for w in snap["warnings"])
