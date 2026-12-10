# PC Pulse

PC Pulse turns an Android phone (or a second Windows screen) into a live hardware monitor
for a Windows PC. A small **agent** on the PC reads CPU, GPU, storage, memory and network
sensors and streams them over the local network; a Flutter **app** shows them as an animated
dashboard. LAN only: no cloud, no account, no telemetry.

The full specification is in [docs/PRD.md](docs/PRD.md).

## Status

| # | Milestone | State |
| --- | --- | --- |
| M1 | Agent core: config, `SensorProvider`, psutil + demo providers, snapshot builder, HTTP/WebSocket server | **Done** |
| M2 | Hardware sensors (LibreHardwareMonitor, NVML) | Not started |
| M3 | Pairing and tray (UDP discovery, tray menu) | Not started (PIN auth and file logging already work) |
| M4 | App skeleton | Not started |
| M5 | Dashboard visuals | Not started |
| M6 | Media and ambient | Not started |
| M7 | Settings and alerts | Not started |
| M8 | Packaging | Not started |

## Agent

### Run for development (any OS)

```bash
cd agent
python -m venv .venv
# Windows:  .venv\Scripts\activate      Linux/macOS:  source .venv/bin/activate
pip install -e ".[dev]"

python -m pcpulse_agent --demo --no-tray      # synthetic data, works anywhere
python -m pcpulse_agent --no-tray             # real sensors (psutil only until M2)
```

On start the agent prints its LAN address and PIN. Options:

| Flag | Meaning |
| --- | --- |
| `--demo` | Serve synthetic, smoothly changing data |
| `--port N` | HTTP/WebSocket port (default 8765) |
| `--bind ADDR` | Bind address (default `0.0.0.0`) |
| `--interval MS` | Sample interval, clamped to 250–5000 ms (default 1000) |
| `--no-tray` | Run in the console without a tray icon |
| `--config PATH` | Use another config file |
| `--log-level LEVEL` | `DEBUG`, `INFO`, `WARNING` or `ERROR` |

Try it:

```bash
curl http://127.0.0.1:8765/api/health
curl "http://127.0.0.1:8765/api/stats?token=<PIN>"
```

### Test and lint

```bash
cd agent
pytest
ruff check .
ruff format --check .
```

### Config and logs

On Windows: `%APPDATA%\PCPulse\config.json` and `%APPDATA%\PCPulse\logs\agent.log`
(5 rotating files of 1 MB). On Linux/macOS: `~/.config/pcpulse/`. The file is created
with defaults and a random 6-digit PIN on first run:

```json
{
  "port": 8765,
  "discovery_port": 8766,
  "bind": "0.0.0.0",
  "interval_ms": 1000,
  "pin": "123456",
  "pin_enabled": true,
  "display_name": null,
  "adapter_include": [],
  "adapter_exclude": [],
  "include_virtual_adapters": false
}
```

`adapter_include` / `adapter_exclude` are case-insensitive substrings of adapter names.
Loopback, Hyper-V, VirtualBox, VMware, Docker, VPN (Tailscale, WireGuard...) and
Bluetooth adapters are hidden unless `include_virtual_adapters` is `true`.

### Protocol (data contract v1)

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/api/health` | `{"ok": true, "v": 1}`, no PIN needed |
| GET | `/api/info?token=PIN` | Static info (see below) |
| GET | `/api/stats?token=PIN` | Latest snapshot |
| WS | `/ws?token=PIN` | `info` once, then the latest `stats`, then a `stats` message every interval |

A wrong or missing PIN gives HTTP 401 `{"error":"invalid_pin"}` or closes the WebSocket
with code 4401. Client messages: `{"type":"set_interval","ms":1000}` (clamped to
250–5000; it changes the agent's sample rate for every client) and
`{"type":"ping","t":<client ms>}`, answered with `{"type":"pong","t":<same>}`. Anything
else is ignored.

The snapshot schema is in [docs/PRD.md](docs/PRD.md#snapshot-schema). Every key is
always present; unknown sensor values are `null`, and lists are empty when nothing was
found. `capabilities` is derived from the data actually read: `cpu_temp`, `cpu_power`,
`gpu`, `gpu_temp`, `disk_health`, `disk_temp`, `fans`, `battery`.

The PRD doesn't spell out the `info` message; the agent sends:

```json
{
  "type": "info", "v": 1, "agent_version": "0.1.0",
  "name": "GAMING-PC", "hostname": "GAMING-PC", "os": "Windows 11 Pro 24H2",
  "cpu_name": "AMD Ryzen 7 5800X", "gpu_names": ["NVIDIA GeForce RTX 3070"],
  "drives": [{"mount": "C:\\", "label": "System", "fs": "NTFS", "total_bytes": 1000202039296, "disk_id": "disk0"}],
  "disks": [{"id": "disk0", "model": "Samsung SSD 980 PRO 1TB"}],
  "capabilities": ["cpu_temp", "gpu"], "warnings": [],
  "interval_ms": 1000, "demo": false, "pin": true
}
```

### Layout

```text
agent/pcpulse_agent/
  __main__.py        CLI and startup
  config.py          config file, PIN generation
  snapshot.py        provider merge (priority LHM > NVML > psutil), capabilities, sampler thread
  server.py          aiohttp HTTP + WebSocket
  rates.py           counter deltas -> bytes/s
  platform_info.py   CPU/OS names, volume labels, drive -> physical disk mapping
  providers/         SensorProvider interface, psutil and demo providers
```
