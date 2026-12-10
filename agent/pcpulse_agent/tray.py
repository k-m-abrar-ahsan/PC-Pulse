"""Tray icon (pystray): status, address, PIN, client count and a small menu."""

from __future__ import annotations

import logging
import os
import subprocess
import sys
import threading
from typing import TYPE_CHECKING

from . import autostart

if TYPE_CHECKING:
    from PIL.Image import Image

    from .runtime import Agent

log = logging.getLogger(__name__)


def make_icon_image(size: int = 64, accent: tuple[int, int, int] = (0, 229, 255)) -> Image:
    """A dark rounded square with a neon pulse line, drawn at runtime (no asset files)."""
    from PIL import Image, ImageDraw, ImageFilter

    scale = 4  # supersample for smooth edges
    s = size * scale
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((0, 0, s - 1, s - 1), radius=s // 5, fill=(14, 17, 28, 255))
    pts = [
        (0.10, 0.55),
        (0.32, 0.55),
        (0.42, 0.25),
        (0.56, 0.80),
        (0.66, 0.45),
        (0.72, 0.55),
        (0.90, 0.55),
    ]
    line = [(x * s, y * s) for x, y in pts]
    glow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(glow).line(line, fill=(*accent, 180), width=s // 9, joint="curve")
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(s // 20)))
    d.line(line, fill=(*accent, 255), width=s // 16, joint="curve")
    return img.resize((size, size), Image.LANCZOS)


def copy_to_clipboard(text: str) -> None:
    if sys.platform == "win32":
        subprocess.run(
            "clip", input=text.encode("utf-16-le"), check=False, creationflags=0x08000000
        )


def message_box(title: str, text: str, block: bool = False) -> None:
    """Information box; non-blocking unless ``block`` (use that just before exiting)."""
    if sys.platform != "win32":
        log.info("%s: %s", title, text)
        return
    import ctypes

    def show() -> None:
        ctypes.windll.user32.MessageBoxW(None, text, title, 0x40 | 0x40000)

    if block:
        show()
    else:
        threading.Thread(target=show, daemon=True).start()


class Tray:
    REFRESH_S = 3.0

    def __init__(self, agent: Agent) -> None:
        import pystray

        self.agent = agent
        self._pystray = pystray
        self._autostart = autostart.is_enabled()
        self._stop = threading.Event()
        self.icon = pystray.Icon("PCPulse", make_icon_image(), self._title(), self._menu())

    def _title(self) -> str:
        a = self.agent
        n = a.client_count
        title = f"PC Pulse: {a.address}  {n} client{'s' if n != 1 else ''}"
        if a.warnings:
            title += "  (!)"
        return title[:127]  # Windows tooltip limit

    def _menu(self):
        Item, Menu = self._pystray.MenuItem, self._pystray.Menu
        a = self.agent

        def status(_: object) -> str:
            text = "Running" + (" (demo)" if a.demo else "")
            n = len(a.warnings)
            return text + (f" - {n} warning{'s' if n > 1 else ''}" if n else "")

        return Menu(
            Item(status, None, enabled=False),
            Item(lambda _: f"Address: {a.address}", None, enabled=False),
            Item(
                lambda _: f"PIN: {a.cfg.pin if a.cfg.pin_enabled else 'off'}", None, enabled=False
            ),
            Item(lambda _: f"Clients: {a.client_count}", None, enabled=False),
            Menu.SEPARATOR,
            Item("Copy address", self._copy_address, default=True),
            Item("Show PIN", self._show_pin),
            Item("Regenerate PIN", self._regenerate_pin, enabled=lambda _: a.cfg.pin_enabled),
            Item("Show warnings", self._show_warnings, visible=lambda _: bool(a.warnings)),
            Item(
                "Start with Windows",
                self._toggle_autostart,
                checked=lambda _: self._autostart,
                visible=sys.platform == "win32",
            ),
            Item("Open config folder", self._open_config),
            Menu.SEPARATOR,
            Item("Quit", self._quit),
        )

    # --- actions -----------------------------------------------------------------

    def _copy_address(self, *_: object) -> None:
        copy_to_clipboard(self.agent.address)
        self.icon.notify(f"Copied {self.agent.address}", "PC Pulse")

    def _show_pin(self, *_: object) -> None:
        pin = self.agent.cfg.pin if self.agent.cfg.pin_enabled else "PIN is switched off"
        message_box("PC Pulse PIN", f"Pairing PIN: {pin}\n\nAddress: {self.agent.address}")

    def _regenerate_pin(self, *_: object) -> None:
        pin = self.agent.regenerate_pin()
        self.icon.update_menu()
        message_box("PC Pulse PIN", f"New pairing PIN: {pin}\n\nConnected apps must re-pair.")

    def _show_warnings(self, *_: object) -> None:
        message_box("PC Pulse warnings", "\n\n".join(self.agent.warnings) or "No warnings")

    def _toggle_autostart(self, *_: object) -> None:
        ok, msg = autostart.set_enabled(not self._autostart)
        if ok:
            self._autostart = not self._autostart
        else:
            message_box("PC Pulse", f"Could not change Start with Windows.\n\n{msg}")
        self.icon.update_menu()

    def _open_config(self, *_: object) -> None:
        folder = self.agent.cfg_path.parent
        if sys.platform == "win32":
            os.startfile(folder)
        else:
            subprocess.run(["xdg-open", str(folder)], check=False)

    def _quit(self, *_: object) -> None:
        self._stop.set()
        self.icon.stop()

    # --- loop --------------------------------------------------------------------

    def _refresh(self) -> None:
        while not self._stop.wait(self.REFRESH_S):
            try:
                self.icon.title = self._title()
                self.icon.update_menu()
            except Exception:
                log.debug("Tray refresh failed", exc_info=True)

    def run(self) -> None:
        """Blocks until Quit is chosen."""
        threading.Thread(target=self._refresh, name="pcpulse-tray", daemon=True).start()
        self.icon.run()
        self._stop.set()
