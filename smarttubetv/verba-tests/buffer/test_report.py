"""Synthetic trace regressions for the unchanged long-playback criteria."""
import contextlib
import io
import tempfile
import unittest

from report import report


def trace(scenario):
    ms = pos = 0
    events = []

    def emit(fields):
        events.append(f"VerbaFlow: ms={ms} {fields}\n")

    def sample(step=1000, playing=True):
        nonlocal ms, pos
        ms += 1000
        pos += step
        emit(f"queue=1 pts={pos + 15500}")
        emit(f"queue=2 pts={pos + 15100}")
        emit(f"clock=3 play={str(playing).lower()} pos={pos} buf=15100")

    def seek(target):
        nonlocal pos, ms
        emit(f"seek={target}")
        emit("state=2")
        ms += 200
        pos = target
        emit("state=3 pos=0 play=true")

    emit("state=2")
    ms = 100
    emit("state=3 pos=0 play=true")
    for k in (1, 2):
        emit(f"begin={k} req={k} tail=0")
        emit(f"done={k} req={k} end=5000 tail=5000 elapsed=500 ttfb=200 bytes=50000 "
             "rate=100000 height=180 codec=avc1 reason=0")
    sample()
    if scenario == "plateau":
        for _ in range(8):
            sample(0)
    if scenario == "creep":
        for _ in range(8):
            sample(10)
    if scenario == "pause":
        sample(0)
        for _ in range(8):
            sample(0, playing=False)
        sample(0)
    if scenario == "seek":
        sample(0)
        seek(180000)
        sample(0)
    if scenario == "reload":
        emit("state=1")
        ms += 20000
        emit("state=2")
        seek(1000)
    for _ in range(1810):
        sample()
    seek(13000)
    sample()
    seek(83000)
    sample()
    return events


class TestGate(unittest.TestCase):
    def gate(self, scenario):
        with tempfile.NamedTemporaryFile(mode="w") as file:
            file.writelines(trace(scenario))
            file.flush()
            with contextlib.redirect_stdout(io.StringIO()):
                report(file.name, True)

    def test_eight_samples_of_stopped_clock_fail_even_with_a_later_good_half_hour(self):
        with self.assertRaises(SystemExit):
            self.gate("plateau")

    def test_accumulated_negligible_motion_fails(self):
        with self.assertRaises(SystemExit):
            self.gate("creep")

    def test_idle_reprepare_during_playback_fails(self):
        with self.assertRaises(SystemExit):
            self.gate("reload")

    def test_pause_and_seek_reset_observation(self):
        self.gate("pause")
        self.gate("seek")

    def test_continuous_reference_passes(self):
        self.gate("continuous")


    def test_refill_timing_excludes_startup_and_duplicate_decisions(self):
        from report import refill_summary
        log = [
            dict(ms=0, state=3),
            dict(ms=10, refill="true", cursor=0, high=16000),
            dict(ms=5100, refill="false"),
            dict(ms=5200, refill="true", cursor=15895, high=16000),
            dict(ms=5204, begin=2),
            dict(ms=5206, begin=1),
            dict(ms=6300, refill="true", cursor=14500, high=16000),
        ]
        self.assertEqual(refill_summary(log), ([15895], [105], [4], [], []))

    def test_seek_does_not_get_credit_for_recovery(self):
        from report import refill_summary
        def clock(ms, buf):
            return dict(ms=ms, clock=3, play="true", buf=buf)
        log = [
            dict(ms=0, state=3), clock(5100, 7000), clock(6000, 6000),
            dict(ms=6300, seek=42000), dict(ms=6410, state=3),
            clock(11420, 15000), clock(12100, 7500), clock(14000, 4100),
            clock(19200, 14400),
        ]
        self.assertEqual(refill_summary(log), ([], [], [], [7100], [4100]))


if __name__ == "__main__":
    unittest.main()
