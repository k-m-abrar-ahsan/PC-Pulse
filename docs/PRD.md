# PC Pulse — Product Requirements Document



## Overview and goals

PC Pulse turns an Android phone into a live hardware monitor for a Windows PC. A small agent on the PC reads CPU, GPU, storage, memory and network sensors and streams them over the local Wi-Fi. A Flutter app shows them as an animated dashboard, with an optional GIF or image panel. The same Flutter app also builds for Windows, so the dashboard can run on a second monitor.

Goals for v1:

- Show CPU and GPU temperature and load, RAM, every drive's usage and SSD health, network and disk throughput, refreshed every second.
- Look good: neon-style gauges, sparkline history, smooth value animation, an ambient mode for an always-on display.
- Pair with no typing: the app finds the PC on the network automatically, protected by a short PIN.
- Install like normal software: a Windows installer for the agent that starts it at logon, an APK for Android and an .exe build of the app for Windows.
- Work fully offline on the LAN, with no cloud service, account or telemetry.

## Users and use cases

The user is the PC's owner: one person, technical, on a home or office Wi-Fi network. The phone usually sits on a stand beside the monitor.

1. **Glance while gaming or rendering.** Check CPU and GPU temperature and load without alt-tabbing out of a full-screen app.
2. **Ambient desk display.** Leave the phone on as a stats screen with a GIF playing behind or beside the numbers.
3. **Check a PC in another room.** See whether a long job is still running and how hot the machine is, from anywhere on the same network.
4. **Second-monitor dashboard.** Run the Windows build of the app on a spare screen or a small USB display.
5. **Spot trouble early.** Get a vibration or notification when a temperature or disk crosses a threshold.

## Architecture

&#91;embedded content: PC Pulse architecture · agent, Wi-Fi link, two display apps\]

The agent pushes one JSON snapshot per second over a WebSocket. Apps find it with a UDP broadcast and never need internet access.

## PC agent requirements

The agent is a Python program that runs on Windows 10/11 x64, in the background with a tray icon. Linux support is best-effort: psutil temperatures plus NVML, with no installer.

### Metrics

| Metric | Source | Notes |
| --- | --- | --- |
| CPU load: total and per core (%) | psutil | Sampled with a non-blocking interval |
| CPU package temperature, per-core temperatures (°C) | LibreHardwareMonitorLib | Needs admin rights |
| CPU clock (MHz), package power (W), model name | LibreHardwareMonitorLib | Name falls back to the platform/registry value |
| GPU name, core load (%), core and hotspot temperature (°C) | LibreHardwareMonitorLib; NVML fallback for NVIDIA | Covers NVIDIA, AMD and Intel; list every GPU |
| GPU VRAM used/total (MB), clock (MHz), power (W), fan (RPM and %) | LibreHardwareMonitorLib; NVML fallback | Null when the sensor is missing |
| RAM used/total, swap used/total (bytes) | psutil |  |
| Each drive: letter/mount, label, filesystem, total/used/free (bytes) | psutil | Skip CD-ROM and empty removable drives |
| Each physical disk: model, temperature (°C), life remaining (%), total written (GB) | LibreHardwareMonitorLib storage sensors | Map physical disks to drive letters where possible |
| Disk read/write rate (bytes/s) | psutil disk counters, delta per sample | Total and per physical disk |
| Network upload/download rate (bytes/s) | psutil net counters, delta per sample | Total plus per active adapter; ignore loopback and virtual adapters by default |
| Motherboard fans (RPM) | LibreHardwareMonitorLib | Optional widget |
| Hostname, OS version, uptime, battery (laptops) | platform, psutil | Battery null on desktops |

### Behaviour

- **Sampling:** build one snapshot every 1 s by default, configurable from 250 ms to 5 s. Read LibreHardwareMonitor on a background thread so a slow sensor never blocks the server.
- **Graceful degradation:** a missing sensor is reported as `null`, never as an error. The agent never crashes on a sensor failure. It reports what it can read in a `capabilities` list and a `warnings` list (for example "not running as admin, CPU temperature unavailable").
- **Sensor providers:** put every source behind one `SensorProvider` interface: `LhmProvider`, `NvmlProvider`, `PsutilProvider` and `DemoProvider`. The agent merges their results with a fixed priority (LHM, then NVML, then psutil).
- **Demo mode:** `--demo` serves synthetic, smoothly changing data, so the app can be built and tested on any machine.
- **Server:** HTTP and WebSocket on TCP 8765, bound to all interfaces by default; port and bind address configurable.
- **Discovery:** a UDP responder on port 8766. It answers the datagram `PCPULSE_DISCOVER` with a JSON reply giving name, host, port, version and whether a PIN is required.
- **Pairing PIN:** a random 6-digit PIN, generated on first run, shown in the tray menu and in the console. Clients pass it as a token. It can be regenerated or switched off in the config.
- **Tray icon (pystray):** shows status, IP:port, PIN and the number of connected clients. Menu items: Copy address, Show PIN, Regenerate PIN, Start with Windows (toggle), Open config folder, Quit.
- **Admin rights:** LibreHardwareMonitor needs admin for CPU temperature, motherboard and some storage sensors. Autostart uses a Task Scheduler task set to "run with highest privileges" at logon, so there is no UAC prompt at each boot. When the agent starts without admin, it still runs and adds a warning.
- **LibreHardwareMonitor driver:** recent LibreHardwareMonitor versions use the PawnIO driver instead of WinRing0. If CPU temperatures come back empty with admin rights, the agent's warning tells the user to install PawnIO. The agent installer offers to download the pinned PawnIO release, check its SHA-256 and install it silently (it isn't bundled: PawnIO's setup comes without a redistribution licence).
- **Approximate CPU temperature fallback:** when no other source has a CPU temperature, the agent reports the hottest plausible ACPI thermal zone (performance counters, else WMI `MSAcpi_ThermalZoneTemperature`) and adds the `cpu_temp_approx` capability; the app labels the value "Approximate temperature".
- **Config:** `%APPDATA%\PCPulse\config.json` with port, discovery port, interval, PIN, PIN on/off, display name and adapter filters. Create it with defaults on first run.
- **Logging:** rotating log file in `%APPDATA%\PCPulse\logs`, 5 files of 1 MB each.
- **Resource budget:** under 2% CPU and under 100 MB RAM on a typical desktop at a 1 s interval.

## Data contract

The agent and the app share one versioned JSON format, `"v": 1`. Any breaking change bumps `v`. The app shows "Update the agent" when the versions don't match.

### Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/api/health` | Returns `{"ok": true, "v": 1}`, with no PIN needed |
| GET | `/api/info?token=PIN` | Static info: hostname, OS, CPU and GPU names, drives, capabilities, agent version |
| GET | `/api/stats?token=PIN` | The latest snapshot, for debugging and simple clients |
| WS | `/ws?token=PIN` | Sends `info` once, then a `stats` message every interval |
| UDP 8766 | `PCPULSE_DISCOVER` | Discovery reply: `{"app":"pcpulse","name":"GAMING-PC","host":"192.168.1.20","port":8765,"v":1,"pin":true}` |

A wrong or missing PIN returns HTTP 401, or closes the WebSocket with code 4401. Messages from client to agent: `{"type":"set_interval","ms":1000}` and `{"type":"ping","t":<client ms>}`. The agent answers a ping with `{"type":"pong","t":...}` so the app can show latency.

### Snapshot schema

Units are in the field names. Every sensor field may be `null`.

```json
{
  "type": "stats",
  "v": 1,
  "ts": 1765347000123,
  "cpu": {
    "name": "AMD Ryzen 7 5800X",
    "load_pct": 37.5,
    "per_core_load_pct": [41.0, 22.5, 60.1, 18.0],
    "temp_c": 61.2,
    "per_core_temp_c": [58.0, 60.5, 62.0, 59.1],
    "clock_mhz": 4450,
    "power_w": 72.4
  },
  "gpus": [
    {
      "name": "NVIDIA GeForce RTX 3070",
      "load_pct": 88.0,
      "temp_c": 67.0,
      "hotspot_c": 79.5,
      "vram_used_mb": 6120,
      "vram_total_mb": 8192,
      "clock_mhz": 1905,
      "power_w": 198.3,
      "fan_rpm": 1650,
      "fan_pct": 55
    }
  ],
  "memory": {
    "used_bytes": 13421772800,
    "total_bytes": 34359738368,
    "swap_used_bytes": 0,
    "swap_total_bytes": 4294967296
  },
  "drives": [
    {
      "mount": "C:\\",
      "label": "System",
      "fs": "NTFS",
      "total_bytes": 1000202039296,
      "used_bytes": 612345678848,
      "disk_id": "disk0"
    }
  ],
  "disks": [
    {
      "id": "disk0",
      "model": "Samsung SSD 980 PRO 1TB",
      "temp_c": 44.0,
      "life_pct": 97,
      "written_gb": 18234,
      "read_bps": 1048576,
      "write_bps": 524288
    }
  ],
  "network": {
    "up_bps": 81920,
    "down_bps": 2457600,
    "adapters": [
      { "name": "Ethernet", "up_bps": 81920, "down_bps": 2457600 }
    ]
  },
  "fans": [ { "name": "CPU Fan", "rpm": 1100 } ],
  "system": {
    "hostname": "GAMING-PC",
    "os": "Windows 11 Pro 24H2",
    "uptime_s": 183045,
    "battery_pct": null,
    "on_ac": null
  },
  "capabilities": ["cpu_temp", "gpu", "disk_health", "fans"],
  "warnings": []
}
```

## Display app requirements

The app is one Flutter codebase built for Android (primary) and Windows. It has four screens: Connect, Dashboard, Media and Settings.

### Connect screen

- On open, scan for agents: send `PCPULSE_DISCOVER` to 255.255.255.255:8766 and to the subnet broadcast address every 2 s for 6 s. List the replies by name and IP.
- Hold an Android `MulticastLock` while scanning, so broadcast traffic is not filtered.
- Offer manual entry of host and port, plus a PIN field.
- Remember paired PCs (name, host, port, PIN) and reconnect to the last one automatically on launch.
- Show clear errors: wrong PIN, agent not found, version mismatch.

### Dashboard screen

The layout is a responsive grid: two columns in portrait, three or four in landscape and on Windows. Users can reorder, show and hide cards.

| Card | Content |
| --- | --- |
| Header bar | PC name, uptime, connection dot (green, amber for stale data, red for disconnected), latency in ms |
| CPU | Radial gauge for load % with temperature in the centre, clock and power below, a strip of per-core load bars |
| GPU | The same gauge style for load and temperature, a VRAM bar, power, fan and hotspot. One card per GPU |
| Temperature history | Sparklines of CPU and GPU temperature over the last 60 s, switchable to 5 min |
| Memory | Ring gauge for RAM used/total, with swap in small text |
| Storage | One row per drive: usage bar, free space, and SSD temperature and life % where available |
| Network | Live upload and download rates with sparklines, units scaled automatically (KB/s, MB/s) |
| Disk activity | Read and write rates with sparklines |
| Fans | Fan RPM list; hidden when the PC reports no fans |

Visual rules:

- Gauges are custom-painted arcs with a gradient that runs green, amber, red against the card's thresholds, plus a soft glow.
- Values animate to new readings over about 400 ms with an ease-out curve. Numbers count up and down rather than jumping.
- A value past its critical threshold pulses gently and gets a warning icon, so color is never the only signal.
- Primary numbers are at least 28 sp, readable at arm's length.
- Data older than 3 s dims the cards and shows "stale". After a disconnect, the app reconnects with backoff (1, 2, 4, 8, max 15 s).
- A sensor value of `null` shows as an em dash. A missing capability hides that part of the card and links to the agent's warning.

Default thresholds, editable in Settings:

| Value | Warning | Critical |
| --- | --- | --- |
| CPU temperature | 75 °C | 90 °C |
| GPU temperature | 75 °C | 85 °C |
| CPU / GPU load | 80% | 95% |
| Drive usage | 85% | 95% |
| SSD temperature | 55 °C | 70 °C |

### Media panel (optional)

- Sources: GIF, PNG, JPG or WebP from device storage (file picker) or from a URL. Copy picked files into app storage so they survive restarts.
- Playlist: several items rotating every N minutes, in order or shuffled.
- Display modes:
  - **Off**
  - **Card:** a media tile in the dashboard grid
  - **Background:** behind the whole dashboard, with opacity and blur sliders
  - **Ambient:** media fills the screen with a compact stats strip (CPU and GPU load and temperature) along one edge
- Ambient mode can dim the screen brightness and starts automatically after N minutes without a touch (optional).
- A "stretch / fit / fill" option for each item.

### Settings screen

- Theme: Neon (default, dark with cyan and magenta accents), Minimal Dark, and Retro Terminal (green phosphor with a scanline effect). An accent colour picker for each theme.
- Units: °C or °F; bits or bytes per second for network.
- Refresh interval (sent to the agent with `set_interval`).
- Thresholds, from the table above.
- Card visibility and order (drag to reorder).
- Keep screen on while the dashboard is visible (wakelock); immersive full screen; orientation lock.
- Alerts: vibrate and/or show a local notification when a critical threshold holds for 10 s, with a 5-minute cooldown per alert. Alerts work only while the app is open (no background service in v1).
- Paired PCs: rename, forget, edit PIN.
- Persist everything with `shared_preferences`.

## Non-functional requirements

| Area | Requirement |
| --- | --- |
| Latency | A sensor change appears in the app within 1.5 s at the 1 s interval |
| Smoothness | Dashboard holds 60 fps on a mid-range Android phone from 2020 or later; no jank when values update |
| Agent footprint | Under 2% CPU and 100 MB RAM at the 1 s interval |
| App footprint | Under 150 MB RAM with one GIF playing; WebSocket traffic under 5 KB per snapshot |
| Reliability | Agent survives sensor errors and client disconnects; app recovers after Wi-Fi drops and PC sleep/wake without a restart |
| Security | LAN only; PIN required by default; no internet access, accounts or telemetry; agent never accepts commands that change the PC |
| Compatibility | Android 8.0 (API 26) and later; Windows 10 and 11 x64 for both the agent and the Windows app |
| Accessibility | Primary values at least 28 sp; warnings use an icon and text as well as colour; supports system font scaling up to 130% |
| Code quality | `ruff` and `flutter analyze` clean; unit tests for parsing, rate calculation and threshold logic |

## Tech stack and repository structure

| Part | Choice | Why |
| --- | --- | --- |
| Agent language | Python 3.12 | Fast to build; good sensor libraries |
| System metrics | `psutil` | CPU, memory, disk, network on every OS |
| Hardware sensors | `LibreHardwareMonitorLib` (.NET Framework 4.7.2 build) loaded via `pythonnet` | The only free library covering CPU, GPU (NVIDIA, AMD, Intel), storage and fan sensors on Windows |
| NVIDIA fallback | `nvidia-ml-py` (NVML) | Works without admin rights |
| Server | `aiohttp` | HTTP and WebSocket in one asyncio process |
| Tray | `pystray` + `Pillow` | Small, Windows-native tray menu |
| Agent packaging | PyInstaller (one-folder) + Inno Setup | One-folder starts faster and triggers fewer antivirus false positives than one-file |
| App | Flutter 3 stable, Dart 3 | One codebase for Android and Windows |
| App state | `riverpod` | Simple stream-driven state |
| App packages | `web_socket_channel`, `shared_preferences`, `file_picker`, `wakelock_plus`, `flutter_local_notifications`, `vibration`, `path_provider` | Kept to well-maintained packages |
| Charts and gauges | Custom `CustomPainter` widgets | Full control over the look; no heavy chart library |

```text
pc-pulse/
├── README.md
├── docs/PRD.md                 # this document
├── agent/
│   ├── pyproject.toml
│   ├── pcpulse_agent/
│   │   ├── __main__.py         # CLI: --demo, --port, --interval, --no-tray
│   │   ├── config.py
│   │   ├── snapshot.py         # merges providers into the v1 schema
│   │   ├── server.py           # aiohttp HTTP + WebSocket
│   │   ├── discovery.py        # UDP responder
│   │   ├── tray.py
│   │   └── providers/
│   │       ├── base.py         # SensorProvider interface
│   │       ├── psutil_provider.py
│   │       ├── lhm_provider.py
│   │       ├── nvml_provider.py
│   │       └── demo_provider.py
│   ├── lib/                    # LibreHardwareMonitorLib + dependency DLLs (fetched, git-ignored)
│   ├── scripts/fetch_lhm.py    # downloads the DLLs from NuGet
│   ├── pcpulse_agent.spec      # PyInstaller
│   ├── installer/pcpulse.iss   # Inno Setup
│   └── tests/
└── app/
    ├── pubspec.yaml
    ├── lib/
    │   ├── main.dart
    │   ├── models/             # Snapshot, Info, Gpu, Drive ... (fromJson)
    │   ├── services/           # discovery, agent connection, alerts, settings
    │   ├── state/              # riverpod providers, history buffers
    │   ├── screens/            # connect, dashboard, media, settings
    │   ├── widgets/            # gauges, sparkline, cards
    │   └── theme/              # neon, minimal, retro
    ├── android/
    ├── windows/
    └── test/
```

## Build, packaging and installation

### Agent (Windows)

1. `python scripts/fetch_lhm.py` downloads the `LibreHardwareMonitorLib` NuGet package and its dependencies, then copies the .NET Framework 4.7.2 DLLs (falling back to the nearest older `net4x` or `netstandard2.0` build of each dependency) into `agent/lib/`. Resolve dependencies from each `.nuspec`, not from a hard-coded list.
2. `pyinstaller pcpulse_agent.spec` builds `dist/PCPulseAgent/` as a one-folder app with the DLLs and tray icon bundled.
3. Inno Setup compiles `installer/pcpulse.iss` into `PCPulseAgent-Setup.exe`. The installer:
   - installs to `Program Files\PCPulse` and adds Start menu shortcuts;
   - adds Windows Firewall inbound rules for TCP 8765 and UDP 8766 on the Private profile only (`netsh advfirewall firewall add rule ...`);
   - creates the logon task: `schtasks /Create /TN "PCPulse Agent" /TR "<path>\PCPulseAgent.exe" /SC ONLOGON /RL HIGHEST /F`;
   - starts the agent when setup finishes;
   - removes the firewall rules and the task on uninstall.
4. For development: `python -m pcpulse_agent --demo --no-tray` runs on any OS.

### App (Android)

1. Add to `android/app/src/main/AndroidManifest.xml`: the `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE`, `WAKE_LOCK`, `VIBRATE` and `POST_NOTIFICATIONS` permissions, and `android:usesCleartextTraffic="true"` on `<application>` (the agent serves plain `ws://` on the LAN).
2. Set `minSdkVersion 26`.
3. Create a release keystore and signing config (kept out of git).
4. `flutter build apk --release --split-per-abi`, then sideload the `arm64-v8a` APK.

### App (Windows)

1. `flutter build windows --release`.
2. Package it with the `msix` package, or a second small Inno Setup script, as `PCPulse-Setup.exe`.
3. The Windows app finds a local agent at `127.0.0.1:8765` without scanning.

### First-run experience

Install the agent on the PC, then note the PIN in the tray menu. Install the APK on the phone and open it. The PC appears in the list; tap it, enter the PIN, and the dashboard opens.

## Implementation milestones

Build in this order. Each milestone ends with passing tests and a commit.

| # | Milestone | Scope | Done when |
| --- | --- | --- | --- |
| M1 | Agent core | Config, `SensorProvider` interface, psutil and demo providers, snapshot builder, aiohttp `/api/*` and `/ws` | `--demo` streams valid v1 snapshots; pytest covers the schema and rate deltas |
| M2 | Hardware sensors | `fetch_lhm.py`, LHM provider via pythonnet, NVML provider, provider merge, admin detection, warnings | On a Windows PC run as admin, CPU and GPU temperatures match the LibreHardwareMonitor app within 2 °C |
| M3 | Pairing and tray | UDP discovery, PIN auth (HTTP 401, WS 4401), tray menu, logging | A UDP probe from another device gets a reply; a wrong PIN is rejected |
| M4 | App skeleton | Models with `fromJson`, discovery service, WebSocket client with backoff, Connect screen, a plain debug screen of raw values | The phone finds the agent, pairs and shows live numbers |
| M5 | Dashboard visuals | Gauge and sparkline painters, all dashboard cards, Neon theme, animations, stale and disconnected states | All cards render with demo data at 60 fps; widget tests pass |
| M6 | Media and ambient | File picker and URL sources, playlist, card, background and ambient modes | A GIF from the phone plays in all three modes and survives an app restart |
| M7 | Settings and alerts | All settings, extra themes, thresholds, card order, alerts, wakelock | Settings persist; a critical threshold held for 10 s triggers one alert |
| M8 | Packaging | PyInstaller spec, Inno Setup script, signed APK, Windows build, README with screenshots | A clean Windows 11 machine goes from installer to live dashboard by following the README |

## Acceptance criteria

- [ ] On a clean Windows 11 PC, the installer finishes, and after a reboot the agent starts at logon with no UAC prompt.
- [ ] The tray menu shows the PC's LAN address and PIN.
- [ ] A phone on the same Wi-Fi lists the PC within 3 s of opening the Connect screen.
- [ ] After pairing, the dashboard shows CPU temperature and load, GPU temperature and load, RAM, every fixed drive's usage, network and disk rates, all updating every second.
- [ ] Values agree with the LibreHardwareMonitor app within 2 °C and with Task Manager within 5 percentage points.
- [ ] Turning the phone's Wi-Fi off and on again shows "reconnecting", then recovers within 10 s; the same happens after the PC sleeps and wakes.
- [ ] A PC with no dedicated GPU, or an agent run without admin, shows dashes and a clear hint instead of crashing.
- [ ] A wrong PIN is rejected with a clear message.
- [ ] A GIF picked from phone storage plays in card, background and ambient modes and is still there after the app restarts.
- [ ] The dashboard holds 60 fps; the agent stays under 2% CPU.
- [ ] The Windows build of the app connects to a local agent and shows the same dashboard.
- [ ] `ruff`, `pytest`, `flutter analyze` and `flutter test` all pass.

## Out of scope for v1

- **Access over the internet.** v1 is LAN only. Users who want remote access can run Tailscale or a similar VPN; the app needs no change for that.
- **Controlling the PC.** No fan curves, shutdown or process killing. The agent is read-only.
- **iOS app and macOS agent.**
- **Several PCs on one dashboard.** v1 shows one PC at a time; switching is done in the Connect screen.
- **Background monitoring.** No Android foreground service; alerts work only while the app is open.
- **Process list** (top apps by CPU or GPU).

Ideas for later: an Android home-screen widget, a Wear OS tile, a now-playing music panel, a custom theme editor, and recording sessions to compare temperatures over time.

## Instructions for Claude Code

1. Save this document as `docs/PRD.md` and treat it as the source of truth. Read it fully before writing code.
2. Work milestone by milestone (M1 to M8). At the end of each milestone, run the tests and linters, update the README, and commit with a clear message. Stop and summarise before starting the next milestone.
3. Don't change the data contract without asking. If a change is needed, bump `v` and update the agent, the app models and the tests together.
4. Build the app against `--demo` mode first, so UI work doesn't depend on Windows hardware. Real sensors only need to work on Windows.
5. Keep every hardware source behind `SensorProvider`. A provider that fails to load is logged and skipped, never fatal.
6. Tests to write:
   - Agent (pytest): snapshot schema, rate calculation from counter deltas, null handling with mocked providers, PIN rejection, discovery reply format.
   - App (flutter test): `fromJson` for full and sparse snapshots, threshold colour logic, unit formatting (bytes, rates, °F), history buffer, a widget test of each card with demo data.
7. Draw gauges and sparklines with `CustomPainter`; don't add a chart library. Use `RepaintBoundary` around animated cards, and repaint only what changed.
8. Never hard-code LAN addresses, PINs or keystore passwords. Keep `agent/lib/`, keystores and build output out of git.
9. List in the README every command needed to run, test and package both parts, on Windows and on a dev machine.
10. If something in this document is ambiguous or not possible, say so and propose an option instead of guessing silently.
