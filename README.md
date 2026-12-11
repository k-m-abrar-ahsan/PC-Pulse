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
| M8 | Packaging: PyInstaller agent, Inno Setup installers, APK signing | **Done** (installers not compiled here: no Inno Setup on this machine) |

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
drives, disk and network rates, uptime, battery), then the **ACPI thermal zones** (an
approximate CPU temperature, used only when nothing above has one). A source that fails
to load is logged and skipped.

- **Without admin rights** the agent still runs: GPU load and memory, drives and rates
  work, but CPU temperature/clock/power, motherboard fans and SSD health are `null` and
  the snapshot carries a "Not running as administrator" warning.
- **With admin rights but no CPU temperature**, the PawnIO driver is missing:
  LibreHardwareMonitor needs it to read the CPU's own sensor (WinRing0, the driver it
  used before, is blocked by Defender as vulnerable). The warning asks you to install
  [PawnIO](https://pawnio.eu); the agent installer offers to do it.
- **Approximate CPU temperature:** without PawnIO (or without admin rights), the agent
  reports the firmware's ACPI thermal zone instead: the "Thermal Zone Information"
  performance counters (no admin needed), else WMI `MSAcpi_ThermalZoneTemperature`. It's a
  motherboard reading, a few degrees off and slow to update, and many desktops don't have
  one. Zones stuck on a firmware default (26.9 or 27.9 °C) are ignored until they change.
  The snapshot then lists `cpu_temp_approx` next to `cpu_temp`, and the app's CPU card
  says "Approximate temperature".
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
| `--autostart on\|off` | Create or delete the Start with Windows task, then exit (needs admin) |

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
(saves it and disconnects every app), **Start with Windows** (a Task Scheduler task at your
logon, with highest privileges, no time limit, also on battery; changing it needs admin
rights), **Open config folder**, **Quit**.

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
`gpu`, `gpu_temp`, `disk_health`, `disk_temp`, `fans`, `battery`, plus `cpu_temp_approx`
when the CPU temperature comes from the ACPI thermal-zone fallback.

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
flutter build apk --release                   # one APK for every phone: build/app/outputs/flutter-apk/app-release.apk
flutter build apk --release --split-per-abi   # or smaller per-CPU APKs: app-<abi>-release.apk
flutter build windows --release               # build/windows/x64/runner/Release/ (needs Visual Studio 2022 with "Desktop development with C++")
```

Release APKs are signed with the debug key unless `app/android/key.properties` exists
(see [Signing the Android app](#signing-the-android-app)).

### What it shows

- **Header:** connection dot (green live, amber stale, red disconnected), PC name, uptime,
  round-trip latency, a warnings badge (tap for the agent's warnings), ambient mode and
  the menu (Media, Settings, switch PC).
- **Cards:** CPU (temperature gauge, load, clock, power, per-core bars), one per GPU
  (temperature, load, VRAM, power, hotspot, fan, clock), temperature history and load
  history (CPU and GPU, 60 s or 5 min), memory, storage (per drive usage, SSD temperature and life), network and disk
  activity (rates with 60 s sparklines), fans. A value the PC can't read shows `—`, with
  a hint that opens the agent's warning.
- **Levels:** green, amber at the warning threshold, red at critical. Warning and
  critical also show an icon and the words HIGH / CRITICAL, and critical cards pulse.
- **Grid:** 2 columns under 640 dp, 3 under 1100 dp, else 4. Cards follow your order, left
  to right; cards in a row share its height. Works in portrait and landscape; text scales
  with the system font size (clamped to 80–130%).
- **Layout:** long-press a card (or menu → **Edit layout**) to drag cards onto each other,
  hide them, and size each one: **Short** (half height: two stack in one cell), **Small**
  (one cell), **Wide** (two cells side by side: the full width on a phone) or **Tall** (two
  cells stacked: the cards after it stack beside it). Settings → Cards does the same.
- **Connection:** reconnects with backoff 1, 2, 4, 8, then every 15 s, and right away when
  the app returns to the foreground. Data older than max(3 s, 2 × interval) is marked
  **STALE** and dimmed. A wrong PIN asks for the PIN again; a different data-contract
  version asks you to update the agent.

### Display mode

For a phone left on the desk as a dedicated PC display. Tap the full-screen button in the
header (or Settings → Display mode → **Start display mode**):

- only the cards you picked for display mode (separate from the dashboard's own list),
  in equal cells, each scaled up to fill its cell, so numbers read from across the room;
- no header, menu, status bar or navigation bar; the screen stays on and it never turns
  into ambient mode;
- **tap** anywhere to show Layout, Edit and Exit for 4 seconds; the back gesture also exits;
- **Layout** edits the cards in place: drag one onto another to move it, and use the
  buttons at its top right to size it (Short, Small, Wide, Tall, as on the dashboard, but
  separate from it) or remove it. A bigger card gets bigger numbers; cards of the same
  size match. Two Short cards share a column, so in landscape both history charts fit next
  to the CPU and GPU;
- when the link drops, a small "Reconnecting…" pill appears in a corner (and cards show
  STALE).

Two designs, chosen in Settings → Display mode:

- **Cards**: the cards you pick, in a grid.
- **Glance**: on true black, CPU and GPU load rings (memory instead when the PC has no
  GPU), their temperatures coloured by level, a 60 s temperature chart with the warning
  threshold dashed (CPU and GPU load instead when the PC reports no temperatures), a large clock and date, and your GIF (added in Media). Made for a
  phone on its side; portrait stacks the same pieces.

![Glance display mode](docs/screenshots/glance-landscape.png)

Also in Settings → Display mode: the cards (tick, drag to reorder, pick a size), columns (Auto picks the
count that makes the cards largest for the screen's shape), orientation, start in display
mode when the app opens, burn-in protection (shifts everything up to 3 px every 2 minutes),
and dimming.

![Display mode, landscape](docs/screenshots/display-landscape-4.png)

![Display mode with Short history cards](docs/screenshots/display-short-landscape.png)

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


## Packaging

### Agent installer (Windows)

Needs the dev environment plus PyInstaller, and [Inno Setup 6](https://jrsoftware.org/isdl.php)
for the last step:

```powershell
cd agent
pip install -e ".[dev,windows,package]"
powershell -ExecutionPolicy Bypass -File scripts\package.ps1
```

`package.ps1` runs, in order:

```powershell
python scripts\fetch_lhm.py                   # agent/lib/
python scripts\make_icon.py                   # build/pcpulse.ico
pyinstaller --noconfirm pcpulse_agent.spec    # dist/PCPulseAgent/PCPulseAgent.exe (one folder, no console)
iscc /DAppVersion=0.2.0 installer\pcpulse_agent.iss   # installer/Output/PCPulseAgentSetup-0.2.0.exe
```

The installer:

- installs to `C:\Program Files\PCPulse` with Start menu shortcuts (agent, logs, uninstall);
- adds inbound firewall rules for `PCPulseAgent.exe` on **private** networks only, the
  same as:

  ```powershell
  netsh advfirewall firewall add rule name="PC Pulse Agent (TCP)" dir=in action=allow protocol=TCP localport=8765 profile=private program="C:\Program Files\PCPulse\PCPulseAgent.exe"
  netsh advfirewall firewall add rule name="PC Pulse Agent (UDP discovery)" dir=in action=allow protocol=UDP localport=8766 profile=private program="C:\Program Files\PCPulse\PCPulseAgent.exe"
  ```

  If Windows calls your home network "Public", switch it to Private (Settings → Network →
  properties) or the app can't reach the agent;
- creates the "PCPulse Agent" logon task (`PCPulseAgent.exe --autostart on`) and starts
  the agent through it, elevated without a UAC prompt. Starting the agent by hand (Start
  menu) also goes through the task, so it always runs with admin rights; if it is already
  running, a second start just says so;
- when PawnIO isn't installed yet (Windows 10 1809 or later), offers to install it:
  downloads the pinned PawnIO release (`PawnIO_setup.exe`, 3.3 MB) from
  [GitHub](https://github.com/namazso/PawnIO.Setup/releases), checks its SHA-256 and runs
  `PawnIO_setup.exe -install -silent` before the agent starts. It's downloaded, not
  bundled, because PawnIO's setup comes without a redistribution licence. If the download
  fails, setup carries on without it;
- on uninstall, stops the agent and removes the task and the firewall rules, then asks
  whether to delete `%APPDATA%\PCPulse` (settings, PIN, logs). PawnIO stays installed,
  since other monitoring tools share it; remove it from Installed apps if you want.

All three choices (autostart, firewall, PawnIO) are checkboxes in the installer. Without autostart the
agent runs unelevated, so CPU temperatures, motherboard fans and SSD health are missing
until you run it as administrator.

### First run

1. Install the agent on the PC. The PC Pulse icon appears in the tray. Right-click it →
   **Show PIN**.
2. Install the app on the phone, open it, pick the PC from the list (or **Add manually**
   with the address from the tray menu) and enter the PIN.
3. If the tray menu shows a warning: "Not running as administrator" means the agent was
   started without the logon task; "PawnIO" means the driver is missing (run the agent
   installer again with "Install the PawnIO driver" ticked, or get it from
   [pawnio.eu](https://pawnio.eu)) and any CPU temperature shown is approximate.

### Windows app installer

```powershell
cd app
flutter build windows --release        # needs Visual Studio 2022, "Desktop development with C++"
iscc installer\pcpulse_app.iss         # installer/Output/PCPulseAppSetup-1.1.3.exe (per-user, no admin)
```

### Signing the Android app

Create a keystore once and keep it (and its passwords) safe and out of git; Play and
existing installs need the same key for every update:

```bash
keytool -genkey -v -keystore ~/pcpulse-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias pcpulse
```

Then create `app/android/key.properties` (git-ignored, like `*.jks`):

```properties
storePassword=<the keystore password>
keyPassword=<the key password>
keyAlias=pcpulse
storeFile=C:/Users/<you>/pcpulse-release.jks
```

and build:

```bash
cd app
flutter build apk --release                     # one APK for every phone (what the GitHub release ships)
flutter build appbundle --release               # for Play
```

Without `key.properties` release builds fall back to the debug key, which is fine for
side-loading onto your own phone. Install with `adb install build/app/outputs/flutter-apk/app-release.apk`
or by copying the APK to the phone.

## Notes and choices

Decisions where the PRD left room, so they're easy to revisit:

- **Ambient dimming** is a black overlay on the app, not the system brightness (which
  needs another permission on Android and doesn't exist on desktop).
- **Stale** means no message for max(3 s, 2 × interval). After 3 × that without data the
  app drops the socket and reconnects.
- **`set_interval`** changes the agent's sample rate for every connected app (one sampler
  for all), not per app.
- **The `info` message** shape is this project's own (see the Protocol section).
- **Disk activity** is the sum of the per-disk rates in the snapshot, summed in the app.
- **Full screen** (immersive) is Android only; on Windows use the window's maximise button.
- **Alerts** watch CPU and GPU temperature and load, drive usage and SSD temperature, and
  only fire while the app is running (no background service).
