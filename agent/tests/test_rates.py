from pcpulse_agent.rates import RateTracker


def test_first_sample_has_no_rate():
    rt = RateTracker()
    assert rt.update({"a": 100}, now=0.0) == {"a": None}


def test_rate_is_delta_over_time():
    rt = RateTracker()
    rt.update({"a": 1_000, "b": 0}, now=10.0)
    rates = rt.update({"a": 3_000, "b": 512}, now=12.0)
    assert rates == {"a": 1_000.0, "b": 256.0}


def test_sub_second_interval():
    rt = RateTracker()
    rt.update({"a": 0}, now=1.0)
    assert rt.update({"a": 250}, now=1.25)["a"] == 1_000.0


def test_counter_reset_gives_zero_not_negative():
    rt = RateTracker()
    rt.update({"a": 5_000}, now=0.0)
    assert rt.update({"a": 10}, now=1.0)["a"] == 0.0
    # ...and the next sample measures from the reset value.
    assert rt.update({"a": 110}, now=2.0)["a"] == 100.0


def test_zero_elapsed_time_is_safe():
    rt = RateTracker()
    rt.update({"a": 0}, now=5.0)
    assert rt.update({"a": 100}, now=5.0)["a"] == 0.0


def test_vanished_key_starts_fresh_when_it_returns():
    rt = RateTracker()
    rt.update({"a": 0, "b": 0}, now=0.0)
    rt.update({"a": 10}, now=1.0)  # "b" (an unplugged adapter) disappears
    assert rt.update({"a": 20, "b": 999}, now=2.0) == {"a": 10.0, "b": None}


def test_uses_injected_clock():
    t = [0.0]
    rt = RateTracker(clock=lambda: t[0])
    rt.update({"a": 0})
    t[0] = 4.0
    assert rt.update({"a": 400})["a"] == 100.0
