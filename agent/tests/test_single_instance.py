import sys

import pytest

from pcpulse_agent.single_instance import InstanceLock, should_hand_off


@pytest.mark.parametrize(
    ("admin", "from_task", "task", "expected"),
    [
        (False, False, True, True),  # Start menu shortcut, task installed: hand off
        (True, False, True, False),  # already elevated
        (False, True, True, False),  # started by the task but not elevated: never loop
        (False, False, False, False),  # no task: just run
    ],
)
def test_hand_off(admin, from_task, task, expected):
    assert should_hand_off(admin, from_task, task) is expected


@pytest.mark.skipif(sys.platform != "win32", reason="named mutex is Windows-only")
def test_second_lock_is_refused_until_released():
    name = "Local\\PCPulseAgentTest"
    a, b = InstanceLock(name), InstanceLock(name)
    assert a.acquire()
    assert not b.acquire()
    a.release()
    assert b.acquire()
    b.release()
