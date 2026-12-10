import asyncio
import json
import socket

import aiohttp
import pytest

from pcpulse_agent.config import Config, load_config
from pcpulse_agent.discovery import PROBE, DiscoveryProtocol, discovery_reply, local_ip_for
from pcpulse_agent.runtime import Agent


def free_port(kind=socket.SOCK_STREAM):
    with socket.socket(socket.AF_INET, kind) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def test_reply_format_matches_contract():
    reply = discovery_reply(name="GAMING-PC", host="192.168.1.20", port=8765, pin=True)
    assert reply == {
        "app": "pcpulse",
        "name": "GAMING-PC",
        "host": "192.168.1.20",
        "port": 8765,
        "v": 1,
        "pin": True,
    }
    assert json.dumps(reply, separators=(",", ":")) == (
        '{"app":"pcpulse","name":"GAMING-PC","host":"192.168.1.20","port":8765,"v":1,"pin":true}'
    )


def test_local_ip_for_loopback():
    assert local_ip_for("127.0.0.1") == "127.0.0.1"


class FakeTransport:
    def __init__(self):
        self.sent = []

    def sendto(self, data, addr):
        self.sent.append((json.loads(data), addr))


def test_protocol_answers_probe_only():
    proto = DiscoveryProtocol(lambda peer: {"peer": peer})
    t = FakeTransport()
    proto.connection_made(t)
    proto.datagram_received(b"hello", ("10.0.0.5", 5000))
    proto.datagram_received(PROBE + b"\n", ("10.0.0.5", 5000))
    assert t.sent == [({"peer": "10.0.0.5"}, ("10.0.0.5", 5000))]


@pytest.fixture
async def running_agent(tmp_path):
    cfg, path = load_config(tmp_path / "config.json")
    cfg.port = free_port()
    cfg.discovery_port = free_port(socket.SOCK_DGRAM)
    cfg.bind = "127.0.0.1"
    cfg.display_name = "Test PC"
    agent = Agent(cfg, path, demo=True)
    task = asyncio.create_task(agent.run())
    for _ in range(100):
        if agent.sampler is not None and agent.sampler._thread.is_alive():
            break
        await asyncio.sleep(0.05)
    yield agent
    agent._stop.set()
    await task


async def test_udp_probe_gets_reply_from_running_agent(running_agent):
    loop = asyncio.get_running_loop()
    got: asyncio.Future = loop.create_future()

    class Client(asyncio.DatagramProtocol):
        def datagram_received(self, data, addr):
            if not got.done():
                got.set_result(json.loads(data))

    transport, _ = await loop.create_datagram_endpoint(Client, local_addr=("127.0.0.1", 0))
    try:
        transport.sendto(PROBE, ("127.0.0.1", running_agent.cfg.discovery_port))
        reply = await asyncio.wait_for(got, 3)
    finally:
        transport.close()
    assert reply == {
        "app": "pcpulse",
        "name": "Test PC",
        "host": "127.0.0.1",
        "port": running_agent.cfg.port,
        "v": 1,
        "pin": True,
    }


async def test_regenerate_pin_saves_and_rejects_old_pin(running_agent):
    agent = running_agent
    old = agent.cfg.pin
    base = f"http://127.0.0.1:{agent.cfg.port}"
    async with aiohttp.ClientSession() as s:
        ws = await s.ws_connect(f"{base}/ws?token={old}")
        await ws.receive(timeout=3)  # info
        new = await asyncio.to_thread(agent.regenerate_pin)
        assert new != old or len(new) == 6
        # The old connection is closed and the old PIN no longer works.
        while (await ws.receive(timeout=3)).type not in (
            aiohttp.WSMsgType.CLOSE,
            aiohttp.WSMsgType.CLOSED,
            aiohttp.WSMsgType.CLOSING,
        ):
            pass
        if new != old:
            assert (await s.get(f"{base}/api/stats?token={old}")).status == 401
        assert (await s.get(f"{base}/api/stats?token={new}")).status == 200
    saved, _ = load_config(agent.cfg_path)
    assert saved.pin == new


def test_agent_banner_mentions_pin_and_discovery(tmp_path):
    agent = Agent(Config(pin="424242"), tmp_path / "c.json", demo=True)
    text = agent.banner()
    assert "424242" in text and "UDP 8766" in text and "DEMO" in text


def test_tray_icon_image():
    pytest.importorskip("PIL")
    from pcpulse_agent.tray import make_icon_image

    img = make_icon_image(64)
    assert img.size == (64, 64) and img.mode == "RGBA"
