"""Agent configuration, stored as JSON in the per-user app-data folder."""

from __future__ import annotations

import contextlib
import json
import logging
import os
import secrets
import sys
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

MIN_INTERVAL_MS = 250
MAX_INTERVAL_MS = 5000


def default_data_dir() -> Path:
    """``%APPDATA%\\PCPulse`` on Windows, ``~/.config/pcpulse`` elsewhere."""
    if sys.platform == "win32":
        base = os.environ.get("APPDATA") or str(Path.home() / "AppData" / "Roaming")
        return Path(base) / "PCPulse"
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "pcpulse"


def new_pin() -> str:
    """A random 6-digit PIN (leading zeros allowed)."""
    return f"{secrets.randbelow(1_000_000):06d}"


def clamp_interval(ms: int | float) -> int:
    return int(min(MAX_INTERVAL_MS, max(MIN_INTERVAL_MS, int(ms))))


@dataclass
class Config:
    port: int = 8765
    discovery_port: int = 8766
    bind: str = "0.0.0.0"
    interval_ms: int = 1000
    pin: str = field(default_factory=new_pin)
    pin_enabled: bool = True
    #: Name shown in the app; ``None`` means use the hostname.
    display_name: str | None = None
    #: Substrings; when non-empty, only adapters whose name contains one are reported.
    adapter_include: list[str] = field(default_factory=list)
    #: Substrings of adapter names to skip, in addition to the built-in virtual list.
    adapter_exclude: list[str] = field(default_factory=list)
    #: Report virtual adapters (Hyper-V, VPN, Docker...) too.
    include_virtual_adapters: bool = False

    def __post_init__(self) -> None:
        self.interval_ms = clamp_interval(self.interval_ms)

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> Config:
        known = {f.name for f in fields(cls)}
        return cls(**{k: v for k, v in data.items() if k in known})


def load_config(path: Path | None = None) -> tuple[Config, Path]:
    """Load the config, creating it with defaults on first run.

    A missing key gets its default and the file is rewritten; an unreadable file is
    kept as ``config.json.bad`` and replaced with defaults. Never raises on bad content.
    """
    path = path or default_data_dir() / "config.json"
    cfg: Config | None = None
    raw: dict[str, Any] | None = None
    if path.exists():
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
            if not isinstance(raw, dict):
                raise ValueError("config root must be an object")
            cfg = Config.from_dict(raw)
        except (OSError, ValueError, TypeError) as exc:
            log.warning("Config %s is invalid (%s); using defaults", path, exc)
            with contextlib.suppress(OSError):
                path.replace(path.with_suffix(".json.bad"))
            raw = None
    if cfg is None:
        cfg = Config()
    if raw != cfg.to_dict():
        save_config(cfg, path)
    return cfg, path


def save_config(cfg: Config, path: Path) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(cfg.to_dict(), indent=2), encoding="utf-8")
        tmp.replace(path)
    except OSError as exc:
        log.warning("Could not write config %s: %s", path, exc)
