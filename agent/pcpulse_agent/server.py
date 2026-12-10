"""HTTP + WebSocket server (aiohttp).

Endpoints (data contract v1):
  GET /api/health           -> {"ok": true, "v": 1}, no PIN
  GET /api/info?token=PIN   -> static info
  GET /api/stats?token=PIN  -> latest snapshot
  WS  /ws?token=PIN         -> "info" once, then "stats" every interval
A wrong or missing PIN gives HTTP 401 or closes the WebSocket with code 4401.
"""

from __future__ import annotations

import asyncio
import json
import logging
import secrets
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from aiohttp import WSMsgType, web

from . import SCHEMA_VERSION
from .config import Config

log = logging.getLogger(__name__)

WS_CLOSE_BAD_PIN = 4401
SEND_TIMEOUT_S = 3.0


def dumps(obj: Any) -> str:
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)


@dataclass(eq=False)
class _Client:
    ws: web.WebSocketResponse
    peer: str
    sending: bool = False


class AgentServer:
    """Holds the latest snapshot and pushes it to connected WebSocket clients.

    ``publish()`` must be called on the server's event loop (use
    ``loop.call_soon_threadsafe`` from the sampler thread).
    """

    def __init__(
        self,
        cfg: Config,
        *,
        info_factory: Callable[[dict[str, Any]], dict[str, Any]],
        set_interval: Callable[[int], int] | None = None,
    ) -> None:
        self.cfg = cfg
        self._info_factory = info_factory
        self._set_interval = set_interval
        self.latest: dict[str, Any] | None = None
        self._latest_text: str | None = None
        self._clients: set[_Client] = set()
        self._tasks: set[asyncio.Future[None]] = set()
        self.app = web.Application()
        self.app.add_routes(
            [
                web.get("/api/health", self.health),
                web.get("/api/info", self.info),
                web.get("/api/stats", self.stats),
                web.get("/ws", self.websocket),
            ]
        )

    # --- state ----------------------------------------------------------------------

    @property
    def client_count(self) -> int:
        return len(self._clients)

    def publish(self, snapshot: dict[str, Any]) -> None:
        self.latest = snapshot
        self._latest_text = dumps(snapshot)
        for client in list(self._clients):
            # Latest-wins: a client still busy with the previous frame skips this one.
            if not client.sending:
                client.sending = True
                task = asyncio.ensure_future(self._send(client, self._latest_text))
                self._tasks.add(task)
                task.add_done_callback(self._tasks.discard)

    async def _send(self, client: _Client, text: str) -> None:
        try:
            await asyncio.wait_for(client.ws.send_str(text), SEND_TIMEOUT_S)
        except Exception as exc:
            log.info("Dropping client %s: %s", client.peer, exc or type(exc).__name__)
            self._clients.discard(client)
            await client.ws.close()
        finally:
            client.sending = False

    def _authorized(self, request: web.Request) -> bool:
        if not self.cfg.pin_enabled:
            return True
        token = request.query.get("token", "")
        return secrets.compare_digest(token.encode(), str(self.cfg.pin).encode())

    def current_info(self) -> dict[str, Any] | None:
        return self._info_factory(self.latest) if self.latest else None

    # --- handlers -------------------------------------------------------------------

    async def health(self, request: web.Request) -> web.Response:
        return web.json_response({"ok": True, "v": SCHEMA_VERSION}, dumps=dumps)

    async def info(self, request: web.Request) -> web.Response:
        if not self._authorized(request):
            return _unauthorized()
        info = self.current_info()
        if info is None:
            return _not_ready()
        return web.json_response(info, dumps=dumps)

    async def stats(self, request: web.Request) -> web.Response:
        if not self._authorized(request):
            return _unauthorized()
        if self._latest_text is None:
            return _not_ready()
        return web.Response(text=self._latest_text, content_type="application/json")

    async def websocket(self, request: web.Request) -> web.WebSocketResponse:
        # Heartbeat pings detect clients that vanished (Wi-Fi off, phone asleep).
        ws = web.WebSocketResponse(heartbeat=10, max_msg_size=64 * 1024)
        await ws.prepare(request)
        peer = request.remote or "?"
        if not self._authorized(request):
            log.info("Rejected WebSocket from %s: bad PIN", peer)
            await ws.close(code=WS_CLOSE_BAD_PIN, message=b"invalid pin")
            return ws

        client = _Client(ws, peer)
        info = self.current_info()
        if info is not None:
            await ws.send_str(dumps(info))
        if self._latest_text is not None:
            await ws.send_str(self._latest_text)
        self._clients.add(client)
        log.info("Client connected: %s (%d total)", peer, self.client_count)
        try:
            async for msg in ws:
                if msg.type == WSMsgType.TEXT:
                    await self._handle_message(client, msg.data)
                elif msg.type == WSMsgType.ERROR:
                    break
        finally:
            self._clients.discard(client)
            log.info("Client disconnected: %s (%d total)", peer, self.client_count)
        return ws

    async def _handle_message(self, client: _Client, data: str) -> None:
        try:
            msg = json.loads(data)
        except ValueError:
            return
        if not isinstance(msg, dict):
            return
        kind = msg.get("type")
        if kind == "ping":
            await client.ws.send_str(dumps({"type": "pong", "t": msg.get("t")}))
        elif kind == "set_interval" and self._set_interval is not None:
            ms = msg.get("ms")
            if isinstance(ms, int | float) and not isinstance(ms, bool):
                applied = self._set_interval(int(ms))
                log.info("Client %s set interval to %d ms", client.peer, applied)
        # Unknown messages are ignored: the agent never accepts commands that change the PC.

    async def close_all(self) -> None:
        for client in list(self._clients):
            await client.ws.close()
        self._clients.clear()


def _unauthorized() -> web.Response:
    return web.json_response({"error": "invalid_pin"}, status=401)


def _not_ready() -> web.Response:
    return web.json_response({"error": "no_data_yet"}, status=503)
