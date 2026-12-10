"""The running agent: providers, sampler, HTTP/WebSocket server and UDP discovery."""

from __future__ import annotations

import asyncio
import logging
import socket
import threading
from collections.abc import Callable
from pathlib import Path
from typing import Any

from aiohttp import web

from . import SCHEMA_VERSION, __version__
from .config import Config, new_pin, save_config
from .discovery import discovery_reply, local_ip_for, start_discovery
from .providers import create_providers
from .server import AgentServer
from .snapshot import Sampler, SnapshotBuilder, info_from

log = logging.getLogger(__name__)


def lan_ip() -> str:
    """The address other LAN devices reach this PC on (no packet is sent)."""
    return local_ip_for("10.255.255.255")


class Agent:
    def __init__(self, cfg: Config, cfg_path: Path, demo: bool = False) -> None:
        self.cfg = cfg
        self.cfg_path = cfg_path
        self.demo = demo
        self.server: AgentServer | None = None
        self.sampler: Sampler | None = None
        self.provider_names: list[str] = []
        self.error: str | None = None
        self.on_ready: Callable[[], None] | None = None
        self._loop: asyncio.AbstractEventLoop | None = None
        self._stop: asyncio.Event | None = None
        self._ready = threading.Event()
        self._thread: threading.Thread | None = None

    # --- info for the tray / console ---------------------------------------------

    @property
    def name(self) -> str:
        latest = self.server.latest if self.server else None
        hostname = latest["system"]["hostname"] if latest else None
        return self.cfg.display_name or hostname or socket.gethostname()

    @property
    def address(self) -> str:
        return f"{lan_ip()}:{self.cfg.port}"

    @property
    def client_count(self) -> int:
        return self.server.client_count if self.server else 0

    @property
    def warnings(self) -> list[str]:
        latest = self.server.latest if self.server else None
        return list(latest["warnings"]) if latest else []

    def banner(self) -> str:
        interval = self.sampler.interval_ms if self.sampler else self.cfg.interval_ms
        return (
            f"\nPC Pulse agent {__version__} (data v{SCHEMA_VERSION})"
            f"{'  [DEMO]' if self.demo else ''}\n"
            f"  Address  : {self.address}\n"
            f"  PIN      : {self.cfg.pin if self.cfg.pin_enabled else 'off'}\n"
            f"  Interval : {interval} ms\n"
            f"  Discovery: UDP {self.cfg.discovery_port}\n"
            f"  Sensors  : {', '.join(self.provider_names) or 'none'}\n"
        )

    # --- actions -----------------------------------------------------------------

    def regenerate_pin(self) -> str:
        self.cfg.pin = new_pin()
        save_config(self.cfg, self.cfg_path)
        log.info("PIN regenerated; disconnecting clients")
        if self._loop and self.server:
            asyncio.run_coroutine_threadsafe(self.server.close_all(), self._loop)
        return self.cfg.pin

    # --- lifecycle ---------------------------------------------------------------

    async def run(self) -> None:
        """Serve until :meth:`stop` is called."""
        self._loop = asyncio.get_running_loop()
        self._stop = asyncio.Event()
        providers, startup_warnings = create_providers(self.cfg, demo=self.demo)
        self.provider_names = [p.name for p in providers]
        builder = SnapshotBuilder(providers, startup_warnings)

        def make_info(snap: dict[str, Any]) -> dict[str, Any]:
            return info_from(
                snap,
                name=self.cfg.display_name,
                interval_ms=self.sampler.interval_ms if self.sampler else self.cfg.interval_ms,
                demo=self.demo,
                pin_required=self.cfg.pin_enabled,
            )

        server = AgentServer(
            self.cfg, info_factory=make_info, set_interval=lambda ms: self.sampler.set_interval(ms)
        )
        self.server = server
        server.publish(builder.build())  # first snapshot before accepting clients
        loop = self._loop
        self.sampler = Sampler(
            builder, self.cfg.interval_ms, lambda s: loop.call_soon_threadsafe(server.publish, s)
        )

        runner = web.AppRunner(server.app, access_log=None, handle_signals=False)
        await runner.setup()
        discovery = None
        try:
            await web.TCPSite(runner, self.cfg.bind, self.cfg.port).start()
            discovery = await start_discovery(
                self.cfg.bind,
                self.cfg.discovery_port,
                lambda peer: discovery_reply(
                    name=self.name,
                    host=local_ip_for(peer),
                    port=self.cfg.port,
                    pin=self.cfg.pin_enabled,
                ),
            )
        except OSError as exc:
            self.error = f"Cannot listen on port {self.cfg.port}/{self.cfg.discovery_port}: {exc}"
            log.error(self.error)
            await runner.cleanup()
            self._ready.set()
            raise SystemExit(self.error) from exc

        self.sampler.start()
        for w in startup_warnings:
            log.warning(w)
        log.info("Agent running on %s", self.address)
        self._ready.set()
        if self.on_ready:
            self.on_ready()
        try:
            await self._stop.wait()
        finally:
            self.sampler.stop()
            if discovery is not None:
                discovery.close()
            await server.close_all()
            await runner.cleanup()
            for p in providers:
                try:
                    p.close()
                except Exception:
                    log.debug("Closing %s failed", p.name, exc_info=True)

    def start_in_thread(self, timeout: float = 30.0) -> bool:
        """Run the agent on a background thread (the tray owns the main thread)."""

        def target() -> None:
            try:
                asyncio.run(self.run())
            except SystemExit:
                pass
            except Exception as exc:
                self.error = str(exc)
                log.exception("Agent crashed")
            finally:
                self._ready.set()

        self._thread = threading.Thread(target=target, name="pcpulse-agent", daemon=True)
        self._thread.start()
        self._ready.wait(timeout)
        return self.error is None

    def stop(self, timeout: float = 10.0) -> None:
        if self._loop and self._stop:
            self._loop.call_soon_threadsafe(self._stop.set)
        if self._thread:
            self._thread.join(timeout)
