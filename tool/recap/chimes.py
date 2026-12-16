"""Rebuild the four offline café cues. No sampled or third-party audio."""
from pathlib import Path
import math
import random
import struct
import wave

RATE = 24000
DESTINATION = Path(__file__).resolve().parents[2] / "assets" / "recap26"


def cue(name, seconds, sample):
    with wave.open(str(DESTINATION / f"{name}.wav"), "wb") as track:
        track.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        frames = bytearray()
        for index in range(round(RATE * seconds)):
            t = index / RATE
            env = min(1, t * 170, (seconds - t) * 14)
            frames.extend(struct.pack("<h", int(7100 * env * sample(t))))
        track.writeframes(frames)


def ring(t, hz):
    if t < 0:
        return 0
    return min(1, t * 280) * math.exp(-6 * t) * (
        math.sin(math.tau * t * hz) + .21 * math.sin(math.tau * t * hz * 2.71)
    )


if __name__ == "__main__":
    rng = random.Random(143)
    cue("bell", 1.05, lambda t: ring(t, 659) + ring(t - .15, 988))
    cue("toast", .72, lambda t: .62 * (ring(t, 1472) + ring(t - .064, 1856)))
    cue("paper", .36, lambda t: rng.uniform(-.48, .48) * math.sin(35 * t) ** 2)
    cue("purr", 1.36, lambda t: (.46 + .25 * math.sin(13 * t)) *
        math.sin(math.tau * 98 * t) * (.65 + .35 * math.cos(155 * t)))
