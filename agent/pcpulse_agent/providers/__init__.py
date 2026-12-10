"""Sensor providers and the factory that loads them in priority order."""

from __future__ import annotations

import logging
from collections.abc import Callable

from ..config import Config
from .base import ProviderUnavailable, Reading, SensorProvider
from .demo_provider import DemoProvider
from .lhm_provider import LhmProvider
from .nvml_provider import NvmlProvider
from .psutil_provider import PsutilProvider

__all__ = [
    "DemoProvider",
    "LhmProvider",
    "NvmlProvider",
    "ProviderUnavailable",
    "PsutilProvider",
    "Reading",
    "SensorProvider",
    "create_providers",
]

log = logging.getLogger(__name__)


def _hardware_factories(cfg: Config) -> list[tuple[str, Callable[[], SensorProvider]]]:
    """Providers in merge priority order: LHM, then NVML, then psutil."""
    return [
        ("lhm", LhmProvider),
        ("nvml", NvmlProvider),
        ("psutil", lambda: PsutilProvider(cfg)),
    ]


def create_providers(cfg: Config, demo: bool = False) -> tuple[list[SensorProvider], list[str]]:
    """Open every available provider. Returns the providers and startup warnings.

    A provider that fails to load is logged and skipped, never fatal.
    """
    factories = [("demo", DemoProvider)] if demo else _hardware_factories(cfg)
    providers: list[SensorProvider] = []
    warnings: list[str] = []
    for name, factory in factories:
        try:
            p = factory()
            p.open()
        except ProviderUnavailable as exc:
            log.info("Provider %s unavailable: %s", name, exc)
            if exc.warn and str(exc):
                warnings.append(str(exc))
            continue
        except Exception as exc:
            log.exception("Provider %s failed to load; skipping it", name)
            warnings.append(f"{name} sensors failed to load: {exc}")
            continue
        log.info("Provider %s loaded", name)
        providers.append(p)
    return providers, warnings
