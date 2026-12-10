import importlib.util
import sys
from pathlib import Path

import pytest

_path = Path(__file__).resolve().parents[1] / "scripts" / "fetch_lhm.py"
_spec = importlib.util.spec_from_file_location("fetch_lhm", _path)
fl = importlib.util.module_from_spec(_spec)
sys.modules["fetch_lhm"] = fl
_spec.loader.exec_module(fl)


@pytest.mark.parametrize(
    ("spec", "expected"),
    [
        ("4.6.3", "4.6.3"),
        ("[1.0.0, )", "1.0.0"),
        ("[1.2]", "1.2"),
        ("[1.2,2.0)", "1.2"),
        ("(,2.0]", None),
        ("", None),
    ],
)
def test_min_version(spec, expected):
    assert fl.min_version(spec) == expected


@pytest.mark.parametrize(
    ("tfm", "expected"),
    [
        (".NETFramework4.7.2", ("netfx", (4, 7, 2))),
        ("net472", ("netfx", (4, 7, 2))),
        ("net45", ("netfx", (4, 5))),
        ("net35", ("netfx", (3, 5))),
        (".NETStandard2.0", ("netstandard", (2, 0))),
        ("netstandard1.3", ("netstandard", (1, 3))),
        ("net8.0", ("netcore", (8, 0))),
        ("net10.0-windows", ("netcore", (10, 0))),
        (None, ("any", ())),
    ],
)
def test_parse_tfm(tfm, expected):
    assert fl.parse_tfm(tfm) == expected


def test_best_tfm_prefers_net472_then_older_netfx_then_netstandard():
    assert fl.best_tfm(["net8.0", "net472", "netstandard2.0"]) == "net472"
    assert fl.best_tfm(["net8.0", "net462", "net461", "netstandard2.0"]) == "net462"
    assert fl.best_tfm(["net48", "netstandard2.0"]) == "netstandard2.0"  # 4.8 > 4.7.2
    assert fl.best_tfm(["net8.0", "netstandard2.0", "netstandard1.3"]) == "netstandard2.0"
    assert fl.best_tfm(["net8.0", "net9.0"]) is None


NUSPEC = """<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2013/05/nuspec.xsd">
  <metadata>
    <id>Example</id>
    <version>1.0.0</version>
    <dependencies>
      <group targetFramework=".NETFramework4.6.2">
        <dependency id="System.Memory" version="4.5.5" />
      </group>
      <group targetFramework="net8.0" />
      <group targetFramework=".NETStandard2.0">
        <dependency id="System.Memory" version="4.5.5" />
        <dependency id="Microsoft.Win32.Registry" version="[5.0.0, )" />
      </group>
    </dependencies>
  </metadata>
</package>"""


def test_parse_nuspec_picks_netfx_group():
    spec = fl.parse_nuspec(NUSPEC)
    assert (spec.id, spec.version) == ("Example", "1.0.0")
    assert spec.dependencies() == [("System.Memory", "4.5.5")]


def test_nuspec_with_only_core_groups_has_no_netfx_dependencies():
    spec = fl.Nuspec("X", "1", {"net8.0": [("A", "1")]})
    assert spec.dependencies() == []


def test_nuspec_flat_dependency_list():
    xml = NUSPEC.replace('<group targetFramework=".NETFramework4.6.2">', "<group>")
    assert ("System.Memory", "4.5.5") in fl.parse_nuspec(xml).dependencies()


def test_select_assemblies_prefers_runtime_folder_and_skips_ref():
    names = [
        "ref/net472/Lib.dll",
        "lib/netstandard2.0/Lib.dll",
        "runtimes/win-x64/lib/net472/Lib.dll",
        "runtimes/win-x64/lib/net472/Lib.xml",
        "runtimes/win-x64/lib/net8.0/Lib.dll",
        "runtimes/win-x86/lib/net472/Lib.dll",
    ]
    assert fl.select_assemblies(names, "win-x64") == (
        "net472",
        ["runtimes/win-x64/lib/net472/Lib.dll"],
    )


def test_select_assemblies_framework_placeholder_copies_nothing():
    tfm, files = fl.select_assemblies(["lib/net462/_._", "lib/netstandard2.0/X.dll"], "win-x64")
    assert tfm == "net462" and files == []
