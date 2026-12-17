"""Rebuild Wild Brews' local PCM cues. Pass --preview to hear them in order.

No recording, synthesizer plug-in or third-party library is required. Times are
seconds, frequencies Hz. Each cue has its own seed so edits stay independent.
"""
import argparse
from math import cos, exp, log10, sin, sqrt, tau
from pathlib import Path
import random
import struct
import wave

ROOT = Path(__file__).resolve().parents[2]
RATE = 24000
DESTINATION = ROOT / "assets" / "recap26"


def write(path, samples):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as track:
        track.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        track.writeframes(struct.pack(f"<{len(samples)}h", *samples))


class Cue:
    def __init__(self, name, duration, db):
        self.name = name
        self.db = db
        self.samples = [0.] * round(duration * RATE)
        self.rng = random.Random(name)

    def layer(self, start, duration, voice):
        offset = round(start * RATE)
        for i in range(min(round(duration * RATE), len(self.samples) - offset)):
            self.samples[offset + i] += voice(i / RATE)

    def ring(self, start, hz, level, decay, attack=.002, glide=0):
        """One damped mode of the vibrating object."""
        self.layer(start, 8 * decay, lambda t:
                   level * (1 - exp(-t / attack)) * exp(-t / decay) *
                   sin(tau * t * (hz + glide * t / 2)))

    def brush(self, start, duration, level, low, high, attack=.35):
        """A narrow or broad band of friction, with an asymmetric swell."""
        a, b = [1 - exp(-tau * f / RATE) for f in (low, high)]
        slow = fast = 0

        def noise(t):
            nonlocal slow, fast
            x = self.rng.uniform(-1, 1)
            slow += a * (x - slow)
            fast += b * (x - fast)
            u = t / duration
            env = min(u / attack, (1 - u) / (1 - attack))
            return (fast - slow) * level * sin(env * tau / 4) ** 2

        self.layer(start, duration, noise)

    def tap(self, start, hz, level):
        self.brush(start, .022, level, 1300, 6200, .08)
        self.ring(start, hz, level * .55, .013, .0008)
        self.ring(start, hz * 2.37, level * .23, .008, .0006)

    def fibres(self, start, duration, count, level):
        r = self.rng.uniform
        for _ in range(count):
            self.brush(start + r(0, duration), r(.003, .021),
                       level * r(.1, 1), r(1100, 3200), 7500, .1)

    def finish(self):
        # A few short, damped reflections from the counter and nearby walls.
        room = self.samples.copy()
        for delay, gain in ((.009, .13), (.017, -.08), (.029, .05), (.043, .03)):
            shift = round(delay * RATE)
            for i in range(shift, len(room)):
                room[i] += gain * self.samples[i - shift]
        for i in range(len(room)):
            fade = min(1, i / 24, (len(room) - 1 - i) / (.052 * RATE))
            room[i] *= .5 - .5 * cos(fade * tau / 2)
        scale = 32767 * 10 ** (self.db / 20) / max(map(abs, room))
        return [round(x * scale) for x in room]


def cafe():
    c = Cue("bell", 1.27, -14)
    # A brass bell rattles back against the same clapper on the return swing.
    for t, amp in ((0, 1), (.172, .65), (.337, .16)):
        c.tap(t, 480, .34 * amp)
        for f, gain, decay in ((663, .47, .24), (995, .53, .19),
                               (1342, .22, .13), (2183, .11, .073)):
            c.ring(t, f, amp * gain, decay)
    yield c

    c = Cue("paper", .39, -13)
    c.tap(0, 380, .52)
    c.brush(.018, .215, .72, 560, 4700, .72)
    c.fibres(.044, .16, 42, .38)
    c.tap(.222, 530, .48)
    c.tap(.246, 297, .39)
    yield c

    c = Cue("purr", 1.72, -17)
    # A soft, irregular throat pulse, briefly easing between breaths.
    t = 0
    while t < 1.62:
        breath = sin(t / 1.62 * tau) ** 2
        amp = (.16 + .84 * breath ** .4) * c.rng.uniform(.86, 1)
        f = c.rng.uniform(97, 104) + 9 * breath
        c.ring(t, f, amp, .022, .008, -270)
        # A gentle second harmonic carries the pulse on small speakers.
        c.ring(t, 2.04 * f, amp * .39, .016, .006)
        c.brush(t, .046, amp * 1.55, 85, 360)
        t += 1 / (23 + 4 * breath + c.rng.uniform(-1, 1))
    c.brush(.05, 1.5, .085, 270, 1250)
    yield c

    c = Cue("toast", .76, -14)
    for t, f in ((0, 1314), (.043, 1646)):
        c.tap(t, 580, .49)
        c.ring(t, f, .63, .12)
        c.ring(t, f * 2.61, .15, .076)
        c.ring(t, f * .42, .2, .052)
    yield c

    c = Cue("lights", 1.17, -16)
    c.tap(0, 526, .39)
    for i, f in enumerate((330, 495, 660, 990)):
        c.ring(.072 * i, f, 1 / (i + 1), .26, .086)
    c.brush(.02, .87, .1, 1300, 5400)
    yield c

    c = Cue("gift", .61, -13)
    c.brush(0, .38, 1.4, 245, 1390, .69)
    c.fibres(.16, .21, 33, .28)
    c.tap(.32, 217, .83)
    c.ring(.323, 135, .37, .048)
    c.tap(.364, 389, .22)
    yield c


def album():
    c = Cue("tear", .65, -11)
    c.brush(0, .15, .76, 630, 3200)
    c.tap(.083, 397, .6)
    for i in range(29):
        # The seam gives way slightly faster towards the far corner.
        t = .106 + .399 * (i / 29) ** .82
        c.brush(t, .031, c.rng.uniform(.25, 1), 400, 4400, .12)
        c.fibres(t, .016, 6, .69)
    c.tap(.523, 685, .45)
    yield c

    c = Cue("turn", .315, -14)
    c.brush(0, .186, 1.45, 445, 1740, .61)
    c.brush(.07, .117, .26, 1600, 6700)
    c.tap(.161, 303, .67)
    c.tap(.179, 630, .23)
    yield c

    c = Cue("pin", .24, -15)
    c.tap(0, 973, .52)
    c.tap(.046, 520, .87)
    c.ring(.047, 1979, .16, .027)
    yield c

    c = Cue("gold", 1.32, -13)
    c.tap(0, 310, .46)
    for i, f in enumerate((247, 494, 742, 988, 1235, 1976)):
        c.ring(.01 * i, f, 1 / (1 + i * .6), .28, .023)
        c.ring(.11 + .019 * i, f * 1.005, .28 / (1 + i), .22, .041)
    c.fibres(.045, .43, 62, .2)
    yield c

    c = Cue("foil", 1.05, -16)
    c.brush(0, .72, .46, 1470, 6800)
    c.fibres(.09, .43, 68, .18)
    for i, f in enumerate((659, 988, 1320, 1316, 1976)):
        c.ring(.051 * i, f, .42 / (1 + .6 * i), .18, .082)
    yield c


def abilities():
    c = Cue("pour", 1.16, -14)
    c.brush(0, .89, .78, 210, 1510)
    c.brush(.15, .67, .13, 2100, 7200)
    for i in range(119):
        t = c.rng.uniform(.042, .82)
        f = c.rng.uniform(340, 1070) + 375 * t
        c.ring(t, f, c.rng.uniform(.02, .28),
               .009, .001, 6500)
    for t, f in ((.01, 423), (.833, 735), (.954, 669)):
        c.ring(t, f, .45, .023, .004, 4700)
    yield c

    c = Cue("grind", .86, -13)
    for t in (0, .31):
        c.brush(t, .35, .9, 160, 1220)
        c.fibres(t + .047, .25, 81, .17)
        for i in range(25):
            c.ring(t + .047 + .01 * i, c.rng.uniform(155, 365),
                   .34 * sin(tau * i / 50), .017)
            c.tap(t + .033 + .011 * i, c.rng.uniform(320, 585),
                  c.rng.uniform(.05, .26))
    c.tap(.684, 350, .65)
    yield c

    c = Cue("stamp", .38, -13)
    c.brush(0, .094, .82, 320, 2310, .77)
    c.tap(.069, 218, 1)
    c.ring(.069, 119, .55, .042, .002, -165)
    c.tap(.178, 405, .32)
    yield c

    c = Cue("rustle", .72, -13)
    c.brush(.02, .455, .78, 550, 2400)
    c.fibres(.057, .32, 48, .26)
    for i in range(24):
        c.tap(.012 + .537 * (i / 24) ** 1.49,
              c.rng.uniform(515, 970), c.rng.uniform(.18, .56))
    yield c

    c = Cue("tick", .62, -16)
    for t, f in ((0, 1130), (.366, 827)):
        c.tap(t, f, .62)
        c.ring(t, f * .53, .18, .022)
    yield c

    c = Cue("wings", .95, -16)
    for t in (0, .123, .269):
        c.brush(t, .16, 1.17, 290, 2690)
        c.fibres(t, .075, 19, .23)
    for t, f in ((.298, 1660), (.466, 2170)):
        c.ring(t, f, .49, .043, .027, 2000 if t < .4 else -3500)
    yield c


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", action="store_true")
    args = parser.parse_args()
    reel = []
    for c in (*cafe(), *album(), *abilities()):
        samples = c.finish()
        write(DESTINATION / f"{c.name}.wav", samples)
        rms = sqrt(sum(x * x for x in samples) / len(samples))
        print(f"{len(reel)/RATE:5.2f}s  {c.name:7s}  peak {c.db} dBFS  "
              f"RMS {20 * log10(rms / 32767):5.1f} dBFS")
        reel.extend(samples)
        reel.extend([0] * round(.22 * RATE))
    if args.preview:
        write(ROOT / "artifacts" / "cafe-sounds.wav", reel)


if __name__ == "__main__":
    main()
