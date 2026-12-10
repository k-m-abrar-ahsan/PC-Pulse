"""Command line: ``python -m pcpulse_agent [--demo] [--port N] [--interval MS] [--no-tray]``."""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import logging
import logging.handlers
import sys
from pathlib import Path

from . import __version__
from .config import clamp_interval, load_config
from .runtime import Agent

log = logging.getLogger("pcpulse_agent")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(prog="pcpulse-agent", description="PC Pulse hardware agent")
    p.add_argument("--demo", action="store_true", help="serve synthetic data (any OS)")
    p.add_argument("--port", type=int, help="HTTP/WebSocket port (default from config: 8765)")
    p.add_argument("--bind", help="bind address (default from config: 0.0.0.0)")
    p.add_argument("--interval", type=int, metavar="MS", help="sample interval, 250-5000 ms")
    p.add_argument("--no-tray", action="store_true", help="run in the console, without a tray icon")
    p.add_argument("--config", type=Path, help="config file (default: %%APPDATA%%\\PCPulse)")
    p.add_argument("--log-level", default="INFO", choices=["DEBUG", "INFO", "WARNING", "ERROR"])
    p.add_argument(
        "--autostart",
        choices=["on", "off"],
        help="create (on) or delete (off) the Start with Windows task, then exit (needs admin)",
    )
    p.add_argument("--from-task", action="store_true", help=argparse.SUPPRESS)
    p.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    return p.parse_args(argv)


def setup_logging(level: str, log_dir: Path) -> None:
    root = logging.getLogger()
    root.setLevel(level)
    fmt = logging.Formatter("%(asctime)s %(levelname)-7s %(name)s: %(message)s")
    if sys.stderr is not None:  # None in a windowed (no console) build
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


def _print(text: str) -> None:
    if sys.stdout is not None:
        print(text, flush=True)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if args.autostart:
        from .autostart import set_enabled

        ok, msg = set_enabled(args.autostart == "on")
        _print(msg)
        return 0 if ok else 1
    cfg, cfg_path = load_config(args.config)
    setup_logging(args.log_level, cfg_path.parent / "logs")
    if args.port:
        cfg.port = args.port
    if args.bind:
        cfg.bind = args.bind
    if args.interval:
        cfg.interval_ms = clamp_interval(args.interval)
    log.info("PC Pulse agent %s, config %s", __version__, cfg_path)
    agent = Agent(cfg, cfg_path, demo=args.demo)

    use_tray = not args.no_tray
    if use_tray:
        try:
            from .tray import Tray
        except ImportError as exc:
            log.warning("Tray unavailable (%s); running in the console", exc)
            use_tray = False

    if not use_tray:
        loop = asyncio.new_event_loop()
        agent.on_ready = lambda: _print(agent.banner())
        task = loop.create_task(agent.run())
        try:
            loop.run_until_complete(task)
        except KeyboardInterrupt:
            agent.stop(timeout=0)
            with contextlib.suppress(BaseException):
                loop.run_until_complete(task)
        except SystemExit as exc:
            log.error("%s", exc)
            return 1
        finally:
            loop.close()
        log.info("Stopped")
        return 0

    from .autostart import TASK_NAME, is_enabled
    from .platform_info import is_admin
    from .single_instance import InstanceLock, run_task, should_hand_off
    from .tray import message_box

    lock = InstanceLock()
    if not lock.acquire():
        log.info("Another agent is already running; exiting")
        message_box(
            "PC Pulse",
            "PC Pulse Agent is already running.\n\n"
            "Look for its icon in the notification area (the ^ next to the clock).",
            block=True,
        )
        return 0
    if should_hand_off(is_admin(), args.from_task, is_enabled()):
        lock.release()
        if run_task(TASK_NAME):
            log.info("Started through the logon task (runs with admin rights)")
            return 0
        lock.acquire()  # the task didn't start: run here, without admin rights

    if not agent.start_in_thread():
        message_box("PC Pulse", f"The agent could not start.\n\n{agent.error}", block=True)
        return 1
    _print(agent.banner())
    try:
        Tray(agent).run()
    except KeyboardInterrupt:
        pass
    finally:
        agent.stop()
    log.info("Stopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
