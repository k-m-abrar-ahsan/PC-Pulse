"""Turn monotonically increasing byte counters into per-second rates."""

from __future__ import annotations

import time
from collections.abc import Callable, Mapping


class RateTracker:
    """Tracks named counters and returns their rate of change in units per second.

    The first sample of a key has no previous value, so its rate is ``None``. A counter
    that goes backwards (wrap-around, adapter reset, disk re-enumerated) yields ``0`` for
    that sample instead of a negative or absurd rate.
    """

    def __init__(self, clock: Callable[[], float] = time.monotonic) -> None:
        self._clock = clock
        self._last: dict[str, tuple[float, float]] = {}

    def update(
        self, counters: Mapping[str, float], now: float | None = None
    ) -> dict[str, float | None]:
        now = self._clock() if now is None else now
        rates: dict[str, float | None] = {}
        for key, value in counters.items():
            prev = self._last.get(key)
            if prev is None:
                rates[key] = None
            else:
                prev_t, prev_v = prev
                dt = now - prev_t
                delta = value - prev_v
                rates[key] = 0.0 if dt <= 0 or delta < 0 else delta / dt
            self._last[key] = (now, value)
        # Forget keys that disappeared so a returning device starts fresh.
        for key in set(self._last) - set(counters):
            del self._last[key]
        return rates
