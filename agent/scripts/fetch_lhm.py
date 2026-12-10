"""Download LibreHardwareMonitorLib and its dependencies from NuGet into agent/lib/.

For each package the .NET Framework 4.7.2 build is used, falling back to the nearest older
net4x build, then to netstandard2.0 (or older netstandard). Dependencies are resolved from
each package's .nuspec, not from a hard-coded list.

    python scripts/fetch_lhm.py                 # latest stable LibreHardwareMonitorLib
    python scripts/fetch_lhm.py --version 0.9.6
    python scripts/fetch_lhm.py --rid win-x64 --out lib

Only the standard library is used, so it runs before the agent's dependencies are installed.
"""

from __future__ import annotations

import argparse
import io
import json
import re
import shutil
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath

FEED = "https://api.nuget.org/v3-flatcontainer"
ROOT_PACKAGE = "LibreHardwareMonitorLib"
TARGET = ("netfx", (4, 7, 2))
USER_AGENT = "pcpulse-fetch-lhm/1"

Version = tuple[int, ...]


# --- pure helpers (unit-tested) -------------------------------------------------------


def parse_version(text: str) -> Version:
    """'4.6.3' -> (4, 6, 3); pre-release and build metadata are ignored."""
    core = re.split(r"[-+]", text.strip(), maxsplit=1)[0]
    parts = [int(p) for p in core.split(".") if p.isdigit()]
    while len(parts) > 1 and parts[-1] == 0 and len(parts) > 3:
        parts.pop()
    return tuple(parts)


def version_key(v: Version) -> Version:
    return v + (0,) * (4 - len(v))


def min_version(spec: str) -> str | None:
    """Lowest version a NuGet range allows: '1.2', '[1.2, )', '[1.2]', '[1.2,2.0)' -> '1.2'."""
    spec = spec.strip()
    if not spec:
        return None
    if spec[0] in "[(":
        lower = spec[1:].split(",")[0].strip().rstrip("])")
        return lower or None
    return spec


def parse_tfm(tfm: str | None) -> tuple[str, Version]:
    """Normalise a target framework: ('netfx'|'netstandard'|'netcore'|'any'|'unknown', version)."""
    if not tfm:
        return ("any", ())
    t = tfm.strip().lower()
    if t.startswith(".netframework"):
        return ("netfx", parse_version(t.removeprefix(".netframework")))
    if t.startswith((".netstandard", "netstandard")):
        return ("netstandard", parse_version(t.split("standard", 1)[1]))
    if t.startswith(".netcoreapp") or t.startswith("netcoreapp"):
        return ("netcore", parse_version(t.split("app", 1)[1]))
    m = re.fullmatch(r"net(\d)(\d)?(\d)?", t)  # net472, net45, net40
    if m:
        return ("netfx", tuple(int(d) for d in m.groups() if d is not None))
    m = re.fullmatch(r"net(\d+\.\d+)(-.+)?", t)  # net8.0, net8.0-windows
    if m:
        return ("netcore", parse_version(m.group(1)))
    return ("unknown", ())


def tfm_score(tfm: str | None, target: tuple[str, Version] = TARGET) -> tuple[int, Version] | None:
    """How well a TFM suits a .NET Framework target; higher is better, None if unusable."""
    family, ver = parse_tfm(tfm)
    _, target_ver = target
    if family == "netfx" and version_key(ver) <= version_key(target_ver):
        return (3, version_key(ver))
    if family == "netstandard" and version_key(ver) <= (2, 0, 0, 0):
        return (2, version_key(ver))
    if family == "any":
        return (1, ())
    return None


def best_tfm(tfms: list[str | None]) -> str | None:
    scored = [(tfm_score(t), t) for t in tfms]
    usable = [(s, t) for s, t in scored if s is not None]
    return max(usable, key=lambda st: st[0])[1] if usable else None


@dataclass
class Nuspec:
    id: str
    version: str
    #: target framework (None = any) -> list of (dependency id, version range)
    groups: dict[str | None, list[tuple[str, str]]] = field(default_factory=dict)

    def dependencies(self) -> list[tuple[str, str]]:
        if not self.groups:
            return []
        tfm = best_tfm(list(self.groups))
        if tfm is None and None not in self.groups:
            # Package declares groups but none for .NET Framework: nothing usable.
            return []
        return self.groups.get(tfm, self.groups.get(None, []))


def parse_nuspec(xml_text: str) -> Nuspec:
    root = ET.fromstring(xml_text)

    def local(el: ET.Element) -> str:
        return el.tag.rsplit("}", 1)[-1]

    meta = next(el for el in root if local(el) == "metadata")
    pid = next(el.text or "" for el in meta if local(el) == "id")
    ver = next(el.text or "" for el in meta if local(el) == "version")
    spec = Nuspec(pid.strip(), ver.strip())
    deps = next((el for el in meta if local(el) == "dependencies"), None)
    if deps is not None:
        for child in deps:
            if local(child) == "group":
                spec.groups[child.get("targetFramework")] = [
                    (d.get("id", ""), d.get("version", ""))
                    for d in child
                    if local(d) == "dependency"
                ]
            elif local(child) == "dependency":  # legacy flat list
                spec.groups.setdefault(None, []).append(
                    (child.get("id", ""), child.get("version", ""))
                )
    return spec


def select_assemblies(names: list[str], rid: str) -> tuple[str | None, list[str]]:
    """Pick the best framework folder in a .nupkg and return (tfm, entries to copy).

    Looks in ``runtimes/<rid>/lib/<tfm>/`` first, then ``lib/<tfm>/``. ``ref/`` folders hold
    reference assemblies only and are never used. A ``_._`` placeholder means the
    framework already provides the assembly, so nothing is copied.
    """
    for prefix in (f"runtimes/{rid}/lib/", "lib/"):
        by_tfm: dict[str, list[str]] = {}
        for n in names:
            if n.lower().startswith(prefix.lower()):
                rest = n[len(prefix) :].split("/")
                if len(rest) == 2 and rest[1]:
                    by_tfm.setdefault(rest[0], []).append(n)
        tfm = best_tfm(list(by_tfm))
        if tfm is not None:
            files = [n for n in by_tfm[tfm] if n.lower().endswith(".dll")]
            return tfm, files
    return None, []


def native_files(names: list[str], rid: str) -> list[str]:
    prefix = f"runtimes/{rid}/native/".lower()
    return [n for n in names if n.lower().startswith(prefix) and n.lower().endswith(".dll")]


# --- network --------------------------------------------------------------------------


def _get(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def available_versions(pid: str) -> list[str]:
    data = json.loads(_get(f"{FEED}/{pid.lower()}/index.json"))
    return list(data["versions"])


def latest_stable(pid: str) -> str:
    stable = [v for v in available_versions(pid) if "-" not in v]
    if not stable:
        raise SystemExit(f"No stable version of {pid} on NuGet")
    return max(stable, key=lambda v: version_key(parse_version(v)))


def download_nupkg(pid: str, version: str, cache: Path) -> tuple[str, bytes]:
    """Download (or read from cache) a package; returns the exact version and its bytes."""
    candidates = [version]
    try:
        # The feed wants the normalised version string ('4.5' -> '4.5.0').
        exact = [
            v
            for v in available_versions(pid)
            if version_key(parse_version(v)) == version_key(parse_version(version))
            and ("-" in v) == ("-" in version)
        ]
        candidates = exact + candidates
    except urllib.error.URLError:
        pass
    for v in dict.fromkeys(candidates):
        path = cache / f"{pid.lower()}.{v.lower()}.nupkg"
        if path.exists():
            return v, path.read_bytes()
        try:
            data = _get(f"{FEED}/{pid.lower()}/{v.lower()}/{pid.lower()}.{v.lower()}.nupkg")
        except urllib.error.HTTPError as exc:
            if exc.code == 404:
                continue
            raise
        cache.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return v, data
    raise SystemExit(f"Package {pid} {version} not found on NuGet")


# --- main -----------------------------------------------------------------------------


def fetch(root_version: str | None, out: Path, rid: str, cache: Path) -> dict[str, object]:
    root_version = root_version or latest_stable(ROOT_PACKAGE)
    # Breadth-first; when several packages need the same dependency, the highest minimum
    # version wins (NuGet's "lowest applicable version" across the graph).
    wanted: dict[str, str] = {ROOT_PACKAGE.lower(): root_version}
    display: dict[str, str] = {ROOT_PACKAGE.lower(): ROOT_PACKAGE}
    resolved: dict[str, tuple[str, zipfile.ZipFile, Nuspec]] = {}
    queue = [ROOT_PACKAGE.lower()]
    while queue:
        key = queue.pop(0)
        version = wanted[key]
        if key in resolved and resolved[key][0] == version:
            continue
        exact, data = download_nupkg(display[key], version, cache)
        zf = zipfile.ZipFile(io.BytesIO(data))
        nuspec_name = next(n for n in zf.namelist() if n.endswith(".nuspec") and "/" not in n)
        spec = parse_nuspec(zf.read(nuspec_name).decode("utf-8-sig"))
        resolved[key] = (exact, zf, spec)
        print(f"  {spec.id} {exact}")
        for dep_id, dep_range in spec.dependencies():
            dep_key = dep_id.lower()
            dep_min = min_version(dep_range) or latest_stable(dep_id)
            current = wanted.get(dep_key)
            if current is None or version_key(parse_version(dep_min)) > version_key(
                parse_version(current)
            ):
                wanted[dep_key] = dep_min
                display[dep_key] = dep_id
                queue.append(dep_key)

    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    manifest: dict[str, object] = {"root": ROOT_PACKAGE, "rid": rid, "packages": []}
    for _key, (version, zf, spec) in sorted(resolved.items()):
        names = zf.namelist()
        tfm, files = select_assemblies(names, rid)
        files += native_files(names, rid)
        copied = []
        for name in files:
            # Only the file name is used, so archive paths can't escape out/.
            target = out / PurePosixPath(name).name
            target.write_bytes(zf.read(name))
            copied.append(target.name)
        note = f"{tfm}: {', '.join(copied)}" if copied else "nothing to copy (framework-provided)"
        print(f"  {spec.id} -> {note}")
        manifest["packages"].append(  # type: ignore[union-attr]
            {"id": spec.id, "version": version, "tfm": tfm, "files": copied}
        )
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    return manifest


def main(argv: list[str] | None = None) -> None:
    agent_dir = Path(__file__).resolve().parents[1]
    p = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    p.add_argument("--version", help=f"{ROOT_PACKAGE} version (default: latest stable)")
    p.add_argument("--rid", default="win-x64", help="runtime identifier (default: win-x64)")
    p.add_argument("--out", type=Path, default=agent_dir / "lib")
    p.add_argument("--cache", type=Path, default=agent_dir / "build" / "nuget-cache")
    args = p.parse_args(argv)
    print(f"Resolving {ROOT_PACKAGE} {args.version or '(latest stable)'} for net472/{args.rid}")
    try:
        fetch(args.version, args.out, args.rid, args.cache)
    except urllib.error.URLError as exc:
        sys.exit(f"Download failed: {exc}")
    print(f"Done: {args.out}")


if __name__ == "__main__":
    main()
