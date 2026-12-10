import json

from pcpulse_agent.config import Config, clamp_interval, load_config, new_pin
from pcpulse_agent.providers.psutil_provider import adapter_allowed, disk_id_for, is_virtual_adapter


def test_first_run_creates_defaults(tmp_path):
    path = tmp_path / "PCPulse" / "config.json"
    cfg, used = load_config(path)
    assert used == path and path.exists()
    data = json.loads(path.read_text())
    assert data["port"] == 8765 and data["discovery_port"] == 8766
    assert data["interval_ms"] == 1000 and data["pin_enabled"] is True
    assert len(cfg.pin) == 6 and cfg.pin.isdigit()


def test_pin_is_stable_across_runs(tmp_path):
    path = tmp_path / "config.json"
    first, _ = load_config(path)
    second, _ = load_config(path)
    assert first.pin == second.pin


def test_missing_keys_get_defaults_and_unknown_keys_are_ignored(tmp_path):
    path = tmp_path / "config.json"
    path.write_text(json.dumps({"port": 9000, "pin": "000042", "mystery": 1}))
    cfg, _ = load_config(path)
    assert cfg.port == 9000 and cfg.pin == "000042" and cfg.discovery_port == 8766
    assert "mystery" not in json.loads(path.read_text())


def test_corrupt_config_is_replaced(tmp_path):
    path = tmp_path / "config.json"
    path.write_text("{ not json")
    cfg, _ = load_config(path)
    assert cfg.port == 8765
    assert (tmp_path / "config.json.bad").exists()
    assert json.loads(path.read_text())["port"] == 8765


def test_interval_is_clamped():
    assert clamp_interval(10) == 250 and clamp_interval(60_000) == 5000
    assert Config(interval_ms=100).interval_ms == 250


def test_pins_are_six_digits():
    assert all(len(p) == 6 and p.isdigit() for p in (new_pin() for _ in range(200)))


def test_virtual_adapters_hidden_by_default():
    for name in (
        "Loopback Pseudo-Interface 1",
        "vEthernet (WSL)",
        "lo",
        "docker0",
        "VirtualBox Host-Only Network",
        "Tailscale",
    ):
        assert is_virtual_adapter(name), name
    for name in ("Ethernet", "Wi-Fi", "eth0", "wlan0", "enp3s0"):
        assert not is_virtual_adapter(name), name


def test_adapter_filters():
    cfg = Config(adapter_include=["wi-fi", "ethernet"], adapter_exclude=["ethernet 2"])
    assert adapter_allowed("Wi-Fi", cfg)
    assert adapter_allowed("Ethernet", cfg)
    assert not adapter_allowed("Ethernet 2", cfg)
    assert not adapter_allowed("eth0", cfg)
    assert adapter_allowed("vEthernet (WSL)", Config(include_virtual_adapters=True))


def test_windows_disk_ids():
    assert disk_id_for("PhysicalDrive0") == "disk0"
    assert disk_id_for("PhysicalDrive12") == "disk12"
