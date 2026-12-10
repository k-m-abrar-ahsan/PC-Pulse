"""UDP discovery: answer ``PCPULSE_DISCOVER`` broadcasts so apps find the agent with no typing.

Reply (JSON):
    {"app":"pcpulse","name":"GAMING-PC","host":"192.168.1.20","port":8765,"v":1,"pin":true}
"""

from __future__ import annotations

import asyncio
import json
import logging
import socket
import sys
from collections.abc import Callable
from typing import Any

from . import SCHEMA_VERSION

log = logging.getLogger(__name__)

PROBE = b"PCPULSE_DISCOVER"


def local_ip_for(peer_ip: str) -> str:
    """Our address on the interface that routes to ``peer_ip`` (no packet is sent)."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect((peer_ip, 9))
            return s.getsockname()[0]
        except OSError:
            return "127.0.0.1"


def discovery_reply(*, name: str, host: str, port: int, pin: bool) -> dict[str, Any]:
    return {
        "app": "pcpulse",
        "name": name,
        "host": host,
        "port": port,
        "v": SCHEMA_VERSION,
        "pin": pin,
    }


class DiscoveryProtocol(asyncio.DatagramProtocol):
    def __init__(self, reply_for: Callable[[str], dict[str, Any]]) -> None:
        self._reply_for = reply_for
        self.transport: asyncio.DatagramTransport | None = None

    def connection_made(self, transport: asyncio.BaseTransport) -> None:
        self.transport = transport  # type: ignore[assignment]

    def datagram_received(self, data: bytes, addr: tuple[str, int]) -> None:
        if data.strip() != PROBE or self.transport is None:
            return
        try:
            reply = self._reply_for(addr[0])
            self.transport.sendto(json.dumps(reply, separators=(",", ":")).encode(), addr)
            log.debug("Discovery reply to %s:%d", *addr)
        except Exception:
            log.exception("Discovery reply to %s failed", addr)

    def error_received(self, exc: Exception) -> None:
        # Windows reports ICMP "port unreachable" from earlier replies here; harmless.
        log.debug("Discovery socket error: %s", exc)


async def start_discovery(
    bind: str, port: int, reply_for: Callable[[str], dict[str, Any]]
) -> asyncio.DatagramTransport:
    loop = asyncio.get_running_loop()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    if sys.platform != "win32":  # on Windows this would let two agents share the port
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.bind((bind, port))
    transport, _ = await loop.create_datagram_endpoint(
        lambda: DiscoveryProtocol(reply_for), sock=sock
    )
    return transport
