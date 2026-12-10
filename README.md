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
| M2 | Hardware sensors: `fetch_lhm.py`, LibreHardwareMonitor via pythonnet, NVML, admin and PawnIO warnings | **Done** (admin-only sensors still to be checked on an elevated run) |
| M3 | Pairing and tray: UDP discovery, PIN auth, tray menu, Start with Windows, logging | **Done** |
| M4 | App skeleton: discovery, pairing, WebSocket client with reconnect, stale state | **Done** |
| M5 | Dashboard: gauges, sparklines, cards, adaptive grid, three themes | **Done** |
| M6 | Media (background, card, ambient) and ambient mode | **Done** |
| M7 | Settings, thresholds, alerts (vibration and notifications) | **Done** (Android APK builds; the Windows app build needs Visual Studio) |
| M8 | Packaging | Not started |

## Agent

### Run for development (any OS)

```bash
cd agent
python -m venv .venv
# Windows:  .venv\Scripts\activate      Linux/macOS:  source .venv/bin/activate
pip install -e ".[dev]"

python -m pcpulse_agent --demo --no-tray      # synthetic data, works anywhere
```

### Real sensors on Windows

```powershell
cd agent
pip install -e ".[dev,windows]"     # adds pythonnet, nvidia-ml-py, pystray, Pillow
python scripts/fetch_lhm.py         # LibreHardwareMonitorLib + dependencies -> agent/lib/
python -m pcpulse_agent --no-tray   # run from an *administrator* terminal for all sensors
```

Sensor sources, merged in this priority: **LibreHardwareMonitor** (CPU temperature, clock
and power; every GPU; SSD temperature, life and data written; motherboard and cooler
fans), then **NVML** (NVIDIA GPUs, no admin needed), then **psutil** (CPU load, memory,
drives, disk and network rates, uptime, battery). A source that fails to load is logged
and skipped.

- **Without admin rights** the agent still runs: GPU load and memory, drives and rates
  work, but CPU temperature/clock/power, motherboard fans and SSD health are `null` and
  the snapshot carries a "Not running as administrator" warning.
- **With admin rights but no CPU temperature**, the warning asks you to install the
  [PawnIO](https://pawnio.eu) driver (or run the LibreHardwareMonitor app once).
- `fetch_lhm.py` takes the latest stable package, or `--version 0.9.6`. It reads every
  `.nuspec` for dependencies and copies the net472 build of each (else the nearest older
  net4x, else netstandard2.0). `agent/lib/` is git-ignored. Set `PCPULSE_LIB_DIR` to load
  the DLLs from somewhere else.
- Linux (best effort): psutil temperatures and fans plus NVML; no LHM.

On start the agent prints its LAN address and PIN. Options:

| Flag | Meaning |
| --- | --- |
| `--demo` | Serve synthetic, smoothly changing data |
| `--port N` | HTTP/WebSocket port (default 8765) |
| `--bind ADDR` | Bind address (default `0.0.0.0`) |
| `--interval MS` | Sample interval, clamped to 250–5000 ms (default 1000) |
| `--no-tray` | Run in the console without a tray icon (default: tray icon) |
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

### Tray and discovery

The tray icon's tooltip shows the address and number of connected apps. Menu: status and
warnings, address, PIN and client count, **Copy address**, **Show PIN**, **Regenerate PIN**
(saves it and disconnects every app), **Start with Windows** (a Task Scheduler logon task
with highest privileges; changing it needs admin rights), **Open config folder**, **Quit**.

Apps find the agent by broadcasting `PCPULSE_DISCOVER` to UDP 8766; the agent answers
`{"app":"pcpulse","name":"GAMING-PC","host":"192.168.1.20","port":8765,"v":1,"pin":true}`,
with `host` set to its address on the interface the probe arrived on.

```bash
python -c "import socket;s=socket.socket(2,2);s.settimeout(2);s.sendto(b'PCPULSE_DISCOVER',('127.0.0.1',8766));print(s.recv(999))"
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
  providers/         SensorProvider interface; lhm, nvml, psutil and demo providers
  discovery.py       UDP discovery responder
  runtime.py         Agent: sampler + server + discovery, PIN regeneration
  tray.py            tray icon and menu
  autostart.py       Start with Windows (Task Scheduler)
agent/scripts/fetch_lhm.py   downloads LibreHardwareMonitorLib from NuGet
```

## App

Flutter 3.47 / Dart 3.13, for Android 8.0+ (API 26) and Windows 10/11.

![Dashboard on a tablet](docs/screenshots/dashboard-neon-tablet.png)

### Run for development

```bash
cd app
flutter pub get
flutter run                       # a connected Android phone, or -d windows
```

Start the agent first (`python -m pcpulse_agent --demo --no-tray` works for UI work). The
app scans the network for agents; pick one and enter the PIN the agent printed (or shown
in the tray menu). If discovery finds nothing (some routers block broadcasts), use
**Add manually** with the PC's address and port. On Windows, **Connect to the agent on
this PC** uses `127.0.0.1:8765`. The app remembers paired PCs and reconnects to the last
one on start.

The phone and the PC must be on the same network, and the Windows firewall must allow TCP
8765 and UDP 8766 on private networks (the installer adds these rules; for a development
run, allow Python when Windows asks, or add the rules from [Packaging](#packaging)).

### Test and lint

```bash
cd app
flutter analyze
flutter test
```

`flutter test` covers the snapshot parser (full and sparse data), formatting, thresholds
and colours, history, alerts (10 s hold, 5 min cooldown), discovery parsing, backoff and
stale timing, settings JSON, the grid layout and playlist order, every card in every
theme at phone and tablet widths and at 130% font size, the dashboard against a fake
connection, and the WebSocket client against a fake agent (reconnect, wrong PIN, version
mismatch). Two optional tests:

```bash
# The Dart client against the real Python agent (start it first with --demo):
PCPULSE_AGENT=127.0.0.1:8765:<PIN> flutter test test/connection_test.dart

# Render the screenshots in docs/screenshots:
PCPULSE_SCREENSHOTS=../docs/screenshots flutter test test/screenshot_test.dart
```

### Build

```bash
flutter build apk --release --split-per-abi   # build/app/outputs/flutter-apk/app-<abi>-release.apk
flutter build windows --release               # build/windows/x64/runner/Release/ (needs Visual Studio 2022 with "Desktop development with C++")
```

Release APKs are signed with the debug key unless `app/android/key.properties` exists
(see [Signing the Android app](#signing-the-android-app)).

### What it shows

- **Header:** connection dot (green live, amber stale, red disconnected), PC name, uptime,
  round-trip latency, a warnings badge (tap for the agent's warnings), ambient mode and
  the menu (Media, Settings, switch PC).
- **Cards:** CPU (temperature gauge, load, clock, power, per-core bars), one per GPU
  (temperature, load, VRAM, power, hotspot, fan, clock), temperature history (60 s or
  5 min), memory, storage (per drive usage, SSD temperature and life), network and disk
  activity (rates with 60 s sparklines), fans. A value the PC can't read shows `—`, with
  a hint that opens the agent's warning.
- **Levels:** green, amber at the warning threshold, red at critical. Warning and
  critical also show an icon and the words HIGH / CRITICAL, and critical cards pulse.
- **Grid:** 2 columns under 640 dp, 3 under 1100 dp, else 4. Works in portrait and
  landscape; text scales with the system font size (clamped to 80–130%).
- **Connection:** reconnects with backoff 1, 2, 4, 8, then every 15 s, and right away when
  the app returns to the foreground. Data older than max(3 s, 2 × interval) is marked
  **STALE** and dimmed. A wrong PIN asks for the PIN again; a different data-contract
  version asks you to update the agent.

### Media and ambient mode

Menu → **Media**: add GIFs, PNG, JPG or WebP from the device (copied into the app's own
storage), or by URL. Each item has its own fit (fit, fill, stretch). Modes:

- **Off**
- **Background**: behind the cards, with opacity and blur.
- **Card**: a media card in the grid.
- **Ambient**: full screen media with a slim stats strip (CPU, GPU, RAM, network). Starts
  from the header button, or by itself after N minutes without a touch (optional), with
  an optional dimming overlay. Tap anywhere to go back.

Several items rotate every N minutes, in order or shuffled.

### Settings

Theme (**Neon**, **Minimal**, **Retro**) and accent colour; °C / °F; bytes/s or bits/s;
update interval (250 ms to 5 s, sent to the agent, which applies it to every app);
warning and critical thresholds (CPU and GPU temperature, load, drive usage, SSD
temperature); card order and visibility; keep the screen on; full screen (Android);
orientation lock; alerts (vibration and/or a notification when a value stays critical for
10 s, at most once per 5 minutes per value); paired PCs (rename, change PIN, forget).

### Layout

```text
app/lib/
  main.dart, app.dart     startup, theme, orientation, first screen
  models/                 snapshot (data contract v1), paired PCs, discovery replies
  services/               discovery (UDP), agent_api (pairing probe), agent_connection
                          (WebSocket, reconnect, ping), alerts, media_store, platform_net
  state/                  Riverpod providers, settings, thresholds, history buffers
  screens/                connect, dashboard, media, settings, PIN dialog
  widgets/                gauges, sparklines (CustomPainter), cards, grid, media, ambient
  theme/                  Neon, Minimal and Retro themes
  util/format.dart        units and number formatting
```

Android: `MainActivity.kt` holds a Wi-Fi multicast lock while scanning (needed to receive
broadcast replies) and lists the subnet broadcast addresses.

