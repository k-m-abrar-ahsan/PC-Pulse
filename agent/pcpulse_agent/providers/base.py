"""The interface every sensor source implements."""

from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any, ClassVar

#: A partial snapshot: any subset of the v1 snapshot keys (``cpu``, ``gpus``, ``memory``,
#: ``drives``, ``disks``, ``network``, ``fans``, ``system``). Missing keys and ``None``
#: values mean "this provider doesn't know"; the snapshot builder fills them from
#: lower-priority providers.
Reading = dict[str, Any]


class ProviderUnavailable(Exception):
    """Raised by :meth:`SensorProvider.open` when the source can't be used on this machine.

    With ``warn=False`` the reason is only logged (e.g. "no NVIDIA GPU", which is normal);
    otherwise it is also shown to the user in the snapshot's ``warnings``.
    """

    def __init__(self, message: str, *, warn: bool = True) -> None:
        super().__init__(message)
        self.warn = warn


class SensorProvider(ABC):
    """One hardware/OS data source.

    Lifecycle: ``open()`` once (may raise :class:`ProviderUnavailable` or anything else, in
    which case the provider is logged and skipped), then ``read()`` once per sample from the
    sampler thread, then ``close()``. ``read()`` should not raise; if it does, the snapshot
    builder logs it and treats the reading as empty for that sample.
    """

    name: ClassVar[str] = "base"

    def open(self) -> None:  # noqa: B027 - optional hook
        """Load libraries, open handles. Raise to mark the provider unavailable."""

    @abstractmethod
    def read(self) -> Reading:
        """Return the current partial snapshot."""

    def warnings(self) -> list[str]:
        """Human-readable problems to surface in the app (e.g. missing admin rights)."""
        return []

    def close(self) -> None:  # noqa: B027 - optional hook
        """Release resources."""
