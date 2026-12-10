import asyncio
import json

import pytest
from aiohttp import WSMsgType
from schema import assert_valid_snapshot

from pcpulse_agent.config import Config, clamp_interval
from pcpulse_agent.providers import DemoProvider
from pcpulse_agent.server import WS_CLOSE_BAD_PIN, AgentServer
from pcpulse_agent.snapshot import SnapshotBuilder, info_from

PIN = "123456"


@pytest.fixture
def builder():
    return SnapshotBuilder([DemoProvider(seed=5)])


@pytest.fixture
def intervals():
    return []


@pytest.fixture
def make_server(builder, intervals):
    def make(**cfg_kwargs):
        cfg = Config(pin=PIN, **cfg_kwargs)

        def set_interval(ms):
            applied = clamp_interval(ms)
            intervals.append(applied)
            return applied

        server = AgentServer(
            cfg,
            info_factory=lambda s: info_from(
                s, name=None, interval_ms=1000, demo=True, pin_required=cfg.pin_enabled
            ),
            set_interval=set_interval,
        )
        server.publish(builder.build())
        return server

    return make


@pytest.fixture
async def client(aiohttp_client, make_server):
    server = make_server()
    c = await aiohttp_client(server.app)
    c.server_obj = server
    return c


async def test_health_needs_no_pin(client):
    resp = await client.get("/api/health")
    assert resp.status == 200
    assert await resp.json() == {"ok": True, "v": 1}


@pytest.mark.parametrize("path", ["/api/info", "/api/stats"])
@pytest.mark.parametrize("query", ["", "?token=", "?token=000000", "?token=1234567"])
async def test_bad_or_missing_pin_is_401(client, path, query):
    resp = await client.get(path + query)
    assert resp.status == 401
    assert (await resp.json())["error"] == "invalid_pin"


async def test_stats_with_pin(client):
    resp = await client.get(f"/api/stats?token={PIN}")
    assert resp.status == 200
    assert_valid_snapshot(await resp.json())


async def test_info_with_pin(client):
    resp = await client.get(f"/api/info?token={PIN}")
    info = await resp.json()
    assert info["type"] == "info" and info["v"] == 1 and info["pin"] is True


async def test_pin_can_be_switched_off(aiohttp_client, make_server):
    c = await aiohttp_client(make_server(pin_enabled=False).app)
    assert (await c.get("/api/stats")).status == 200
    ws = await c.ws_connect("/ws")
    assert json.loads((await ws.receive()).data)["type"] == "info"
    await ws.close()


async def test_ws_bad_pin_closes_with_4401(client):
    ws = await client.ws_connect("/ws?token=999999")
    msg = await ws.receive()
    assert msg.type == WSMsgType.CLOSE
    assert ws.close_code == WS_CLOSE_BAD_PIN


async def test_ws_sends_info_then_stats_then_pushes_updates(client, builder):
    ws = await client.ws_connect(f"/ws?token={PIN}")
    info = json.loads((await ws.receive(timeout=2)).data)
    assert info["type"] == "info"
    first = json.loads((await ws.receive(timeout=2)).data)
    assert_valid_snapshot(first)

    client.server_obj.publish(builder.build())
    pushed = json.loads((await ws.receive(timeout=2)).data)
    assert pushed["type"] == "stats" and pushed["ts"] >= first["ts"]
    assert client.server_obj.client_count == 1
    await ws.close()
    await asyncio.sleep(0.05)
    assert client.server_obj.client_count == 0


async def test_ws_ping_pong(client):
    ws = await client.ws_connect(f"/ws?token={PIN}")
    await ws.receive(timeout=2)  # info
    await ws.receive(timeout=2)  # stats
    await ws.send_str(json.dumps({"type": "ping", "t": 1765347000123}))
    assert json.loads((await ws.receive(timeout=2)).data) == {"type": "pong", "t": 1765347000123}
    await ws.close()


async def test_ws_set_interval_is_clamped(client, intervals):
    ws = await client.ws_connect(f"/ws?token={PIN}")
    for ms in (500, 10, 99_999, "fast", True):
        await ws.send_str(json.dumps({"type": "set_interval", "ms": ms}))
    await ws.send_str(json.dumps({"type": "ping", "t": 1}))  # barrier: wait until handled
    while json.loads((await ws.receive(timeout=2)).data)["type"] != "pong":
        pass
    assert intervals == [500, 250, 5000]
    await ws.close()


async def test_ws_ignores_junk_and_unknown_commands(client):
    ws = await client.ws_connect(f"/ws?token={PIN}")
    await ws.receive(timeout=2)
    await ws.receive(timeout=2)
    for junk in ("not json", "[1,2]", json.dumps({"type": "shutdown"})):
        await ws.send_str(junk)
    await ws.send_str(json.dumps({"type": "ping", "t": 2}))
    assert json.loads((await ws.receive(timeout=2)).data)["type"] == "pong"
    await ws.close()
