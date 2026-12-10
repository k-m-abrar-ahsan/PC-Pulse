import xml.etree.ElementTree as ET

from pcpulse_agent import autostart

NS = {"t": "http://schemas.microsoft.com/windows/2004/02/mit/task"}


def parse(xml: str) -> ET.Element:
    # ElementTree refuses an encoding declaration on a str; drop it.
    return ET.fromstring(xml.split("?>", 1)[1])


def test_task_runs_forever_elevated_and_on_battery():
    exe = r"C:\Program Files\PCPulse\PCPulseAgent.exe"
    root = parse(autostart.task_xml(exe, "", r"PC\Me", "C:\\"))
    s = root.find("t:Settings", NS)
    assert s.findtext("t:ExecutionTimeLimit", namespaces=NS) == "PT0S"
    assert s.findtext("t:DisallowStartIfOnBatteries", namespaces=NS) == "false"
    assert s.findtext("t:StopIfGoingOnBatteries", namespaces=NS) == "false"
    p = root.find("t:Principals/t:Principal", NS)
    assert p.findtext("t:RunLevel", namespaces=NS) == "HighestAvailable"
    assert p.findtext("t:UserId", namespaces=NS) == r"PC\Me"
    assert root.findtext("t:Triggers/t:LogonTrigger/t:UserId", namespaces=NS) == r"PC\Me"
    cmd = root.findtext("t:Actions/t:Exec/t:Command", namespaces=NS)
    assert cmd == exe


def test_values_are_escaped():
    root = parse(autostart.task_xml("C:\\a&b\\x.exe", '-m "x"<y>', "D\\U&V", "C:\\a&b"))
    assert root.findtext("t:Actions/t:Exec/t:Command", namespaces=NS) == "C:\\a&b\\x.exe"
    assert root.findtext("t:Actions/t:Exec/t:Arguments", namespaces=NS) == '-m "x"<y>'


def test_dev_launch_uses_the_module():
    _program, args = autostart.launch_target()
    assert args == "-m pcpulse_agent --from-task"
    assert autostart.launch_command().endswith("-m pcpulse_agent --from-task")


def test_frozen_launch_marks_the_task(monkeypatch):
    monkeypatch.setattr("sys.frozen", True, raising=False)
    monkeypatch.setattr("sys.executable", r"C:\Program Files\PCPulse\PCPulseAgent.exe")
    assert autostart.launch_target() == (
        r"C:\Program Files\PCPulse\PCPulseAgent.exe",
        "--from-task",
    )
