# PyInstaller spec for the agent: a one-folder, windowed build in dist/PCPulseAgent/.
#
#   python scripts/fetch_lhm.py      # agent/lib/ (LibreHardwareMonitorLib and dependencies)
#   python scripts/make_icon.py      # build/pcpulse.ico
#   pyinstaller --noconfirm pcpulse_agent.spec
#
# lib/ is copied next to the exe as dist/PCPulseAgent/lib, where the LHM provider looks
# for it when frozen. Without lib/ the build still works (no LHM sensors).
from pathlib import Path

from PyInstaller.utils.hooks import collect_all

HERE = Path(SPECPATH)
datas, binaries, hiddenimports = [], [], []
for pkg in ("pythonnet", "clr_loader", "pystray"):
    d, b, h = collect_all(pkg)
    datas += d
    binaries += b
    hiddenimports += h
hiddenimports += ["clr", "pynvml", "pystray._win32", "PIL._tkinter_finder"]

lib = HERE / "lib"
if (lib / "LibreHardwareMonitorLib.dll").exists():
    datas.append((str(lib), "lib"))
else:
    print("WARNING: agent/lib is empty; run scripts/fetch_lhm.py for LHM sensors")

icon = HERE / "build" / "pcpulse.ico"

a = Analysis(
    [str(HERE / "packaging" / "run_agent.py")],
    pathex=[str(HERE)],
    binaries=binaries,
    datas=datas,
    hiddenimports=hiddenimports,
    excludes=["tkinter", "pytest", "ruff"],
    noarchive=False,
)
pyz = PYZ(a.pure)
exe = EXE(
    pyz,
    a.scripts,
    [],
    exclude_binaries=True,
    name="PCPulseAgent",
    console=False,
    icon=str(icon) if icon.exists() else None,
    version=None,
    uac_admin=False,
)
coll = COLLECT(exe, a.binaries, a.datas, name="PCPulseAgent")
