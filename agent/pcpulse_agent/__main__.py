"""Command line: ``python -m pcpulse_agent [--demo] [--port N] [--interval MS] [--no-tray]``."""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import logging
import logging.handlers
import socket
import sys
from pathlib import Path

from aiohttp import web

from . import SCHEMA_VERSION, __version__
from .config import Config, clamp_interval, load_config
from .providers import create_providers
from .server import AgentServer
from .snapshot import Sampler, SnapshotBuilder, info_from

log = logging.getLogger("pcpulse_agent")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(prog="pcpulse-agent", description="PC Pulse hardware agent")
    p.add_argument("--demo", action="store_true", help="serve synthetic data (any OS)")
    p.add_argument("--port", type=int, help="HTTP/WebSocket port (default from config: 8765)")
    p.add_argument("--bind", help="bind address (default from config: 0.0.0.0)")
    p.add_argument("--interval", type=int, metavar="MS", help="sample interval, 250-5000 ms")
    p.add_argument("--no-tray", action="store_true", help="run without the tray icon")
    p.add_argument("--config", type=Path, help="config file (default: %%APPDATA%%\\PCPulse)")
    p.add_argument("--log-level", default="INFO", choices=["DEBUG", "INFO", "WARNING", "ERROR"])
    p.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    return p.parse_args(argv)


def setup_logging(level: str, log_dir: Path) -> None:
    root = logging.getLogger()
    root.setLevel(level)
    fmt = logging.Formatter("%(asctime)s %(levelname)-7s %(name)s: %(message)s")
    console = logging.StreamHandler()
    console.setFormatter(fmt)
    root.addHandler(console)
    try:
        log_dir.mkdir(parents=True, exist_ok=True)
        fh = logging.handlers.RotatingFileHandler(
            log_dir / "agent.log", maxBytes=1_000_000, backupCount=4, encoding="utf-8"
        )
        fh.setFormatter(fmt)
        root.addHandler(fh)
    except OSError as exc:
        log.warning("File logging disabled: %s", exc)
    logging.getLogger("aiohttp.access").setLevel(logging.WARNING)


def lan_ip() -> str:
    """The address other LAN devices reach this PC on (no packet is sent)."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("10.255.255.255", 1))
            return s.getsockname()[0]
        except OSError:
            return "127.0.0.1"


async def serve(cfg: Config, demo: bool) -> None:
    providers, startup_warnings = create_providers(cfg, demo=demo)
    builder = SnapshotBuilder(providers, startup_warnings)
    loop = asyncio.get_running_loop()
    sampler: Sampler | None = None

    def make_info(snap: dict) -> dict:
        return info_from(
            snap,
            name=cfg.display_name,
            interval_ms=sampler.interval_ms if sampler else cfg.interval_ms,
            demo=demo,
            pin_required=cfg.pin_enabled,
        )

    server = AgentServer(
        cfg, info_factory=make_info, set_interval=lambda ms: sampler.set_interval(ms)
    )
    server.publish(builder.build())  # first snapshot before accepting clients
    sampler = Sampler(
        builder, cfg.interval_ms, lambda snap: loop.call_soon_threadsafe(server.publish, snap)
    )

    runner = web.AppRunner(server.app, access_log=None, handle_signals=False)
    await runner.setup()
    site = web.TCPSite(runner, cfg.bind, cfg.port)
    try:
        await site.start()
    except OSError as exc:
        await runner.cleanup()
        raise SystemExit(f"Cannot listen on {cfg.bind}:{cfg.port}: {exc}") from exc

    sampler.start()
    host = lan_ip()
    print(
        f"\nPC Pulse agent {__version__} (data v{SCHEMA_VERSION}){'  [DEMO]' if demo else ''}\n"
        f"  Address : {host}:{cfg.port}\n"
        f"  PIN     : {cfg.pin if cfg.pin_enabled else 'off'}\n"
        f"  Interval: {sampler.interval_ms} ms\n"
        f"  Sensors : {', '.join(p.name for p in providers) or 'none'}\n",
        flush=True,
    )
    for w in startup_warnings:
        log.warning(w)
    try:
        await asyncio.Event().wait()  # run until cancelled (Ctrl+C)
    finally:
        sampler.stop()
        await server.close_all()
        await runner.cleanup()
        for p in providers:
            try:
                p.close()
            except Exception:
                log.debug("Closing %s failed", p.name, exc_info=True)


def main(argv: list[str] | None = None) -> None:
    args = parse_args(argv)
    cfg, cfg_path = load_config(args.config)
    setup_logging(args.log_level, cfg_path.parent / "logs")
    if args.port:
        cfg.port = args.port
    if args.bind:
        cfg.bind = args.bind
    if args.interval:
        cfg.interval_ms = clamp_interval(args.interval)
    if not args.no_tray:
        # The tray icon arrives in milestone M3; until then the agent runs in the console.
        log.info("Tray icon not available yet; running in the console")
    log.info("Config: %s", cfg_path)
    with contextlib.suppress(KeyboardInterrupt):
        asyncio.run(serve(cfg, args.demo))
    log.info("Stopped")


if __name__ == "__main__":
    sys.exit(main())
