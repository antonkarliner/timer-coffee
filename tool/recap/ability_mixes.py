"""Mix the final card and globe effects from the original mono café edits.

Offsets and trims are seconds. Gain is a peak target in dBFS. Keep the
inputs separate so an edited cue never becomes another cue’s source.
"""

import numpy as np


def mixes(original, rate):
    output = {}

    def i(seconds):
        return round(seconds * rate)

    def src(
        name, a=0, b=None, speed=1, fade=0.004, tail=0.04, lo=80, hi=7900, reverse=False
    ):
        x = (
            np.asarray(original[name][i(a) : None if b is None else i(b)], dtype=float)
            / 32768
        )
        if reverse:
            x = x[::-1]
        x = np.interp(np.arange(0, len(x) - 1, speed), np.arange(len(x)), x)
        f = np.fft.rfftfreq(len(x), 1 / rate)
        x = np.fft.irfft(
            np.fft.rfft(x) * (1 - np.exp(-((f / lo) ** 2))) * np.exp(-((f / hi) ** 4)),
            n=len(x),
        )
        t = np.arange(len(x)) / rate
        return x * np.clip(t / fade, 0, 1) * np.clip((t[-1] - t) / tail, 0, 1)

    track = None

    def section(duration=1.65):
        nonlocal track
        track = np.zeros(i(duration))

    def add(at, clip, db, echo=0):
        start = i(at)
        length = min(len(clip), len(track) - start)
        if length <= 0:
            return
        gain = 10 ** (db / 20) / max(abs(clip))
        track[start : start + length] += clip[:length] * gain
        if echo:
            for delay, loss in [
                (0.031, 19),
                (0.052, 20),
                (0.089, 24),
                (0.124, 29),
                (0.178, 32),
                (0.264, 36),
                (0.38, 39),
                (0.5, 43),
            ]:
                add(at + delay * echo, clip, db - loss)

    def save(name):
        y = track * np.minimum(1, np.arange(len(track))[::-1] / (rate * 0.05))
        if abs(y).max() > 0.5:
            y *= 0.5 / abs(y).max()
        output[name] = (y * 32767).astype("<i2").tolist()

    # Split Shift. A bright breakfast cup answers a deeper evening cup.
    section(1.95)
    add(0.01, src("cupSizes", 0.04, 0.47, speed=1.09, hi=7400), -8)
    add(0.068, src("dawn", 0.239, 0.968, fade=0.045, tail=0.145), -21)
    add(0.949, src("cupSizes", 0.956, 1.71, speed=0.89, hi=3600), -8)
    add(1.023, src("owl", 0.276, 1.205, speed=1.00, fade=0.094, tail=0.179), -18)
    save("shift")
    # Scales. Weight seating and a short tare note.
    section()
    for j in range(3):
        a = 0.038 + j * 0.51945
        add(
            a,
            src("cupSizes", 0.066, 0.458, speed=1.12 - j * 0.115, hi=3750, tail=0.102),
            -9 + j * 0.65,
        )
        add(
            a + 0.118,
            src("gold", 0.015, 0.169, speed=[1.06, 1.19, 1.416][j], hi=4000, tail=0.08),
            -23 + j * 0.5,
        )
    save("weigh")
    # Rocking balance and calm.
    section()
    for j, (at, speed) in enumerate([(0.095, 1.13), (0.601, 0.88), (1.095, 1.04)]):
        add(at, src("spoon", 0.527, 0.86, speed=speed, hi=4600), -8.5 - j)
    add(1.235, src("cupSizes", 0.975, 1.69, hi=4300), -9)
    save("balance")
    # Press. Pressure, hiss and a soft stop.
    section()
    add(0.006, src("curtains", 0.16, 0.671, speed=0.78, fade=0.046, hi=4000), -14)
    add(
        0.262,
        src("fineStream", 0.38, 1.46, fade=0.08, tail=0.175, speed=1.12, hi=6200),
        -13,
    )
    add(
        0.56,
        src("curtains", 0.857, 1.42, speed=1.07, fade=0.06, tail=0.11, hi=3800),
        -15,
    )
    add(1.111, src("dip", 0.114, 0.443, speed=1.1, hi=3000), -11)
    save("press")
    # Neapolitan. Turn, seat, gurgle.
    section()
    add(0.00, src("frenchPress", 0.122, 0.49, speed=1.29, hi=4700), -14)
    add(0.225, src("regular", 0.32, 0.60, speed=0.78), -7)
    add(
        0.342, src("pour", 0.39, 1.55, fade=0.025, tail=0.23, speed=0.95, hi=5700), -7.5
    )
    save("flipPot")
    # Branching Out. A thin stream becomes three drops.
    section()
    add(0.03, src("rain", 0.217, 1.87, speed=1.02, hi=6000, tail=0.25), -12)
    add(
        0.047,
        src("fineStream", 0.23, 1.23, speed=1.26, fade=0.08, tail=0.24, hi=5700),
        -13,
    )
    for j, t in enumerate([0.76, 1.026, 1.285]):
        add(t, src("phin", 0.235, 0.513, speed=1.08 - j * 0.125), -8.5 - j * 0.45)
    save("branch")
    # Night visitor. A rising note under a stream recorded in reverse.
    section()
    add(
        0.02,
        src(
            "fineStream",
            0.07,
            1.54,
            speed=0.95,
            reverse=True,
            fade=0.22,
            tail=0.29,
            hi=2200,
        ),
        -19,
    )
    w = src("gold", 0, 0.19, speed=0.62, reverse=True, hi=2400, fade=0.1, tail=0.01)
    for j in range(5):
        a = j * 0.25972
        add(a, w, -20 + j, echo=0.6)
        add(
            a + 0.195,
            src(
                "gold",
                0.001,
                0.17,
                speed=[0.5, 0.57, 0.667, 0.75, 1][j],
                hi=2400,
                tail=0.12,
            ),
            -22 + j * 0.8,
            echo=1.45,
        )
    save("lift")
    # Starkeeper. Night air and a descending goodnight phrase.
    section(1.88)
    add(0, src("forest", 0.075, 1.24, speed=0.655, hi=3400, fade=0.195, tail=0.35), -17)
    for j, t in enumerate([0.05, 0.425, 0.915]):
        add(
            t,
            src(
                "gold",
                0.393,
                1.74,
                speed=[1.0, 1.5, 1.26][j],
                hi=1950,
                fade=0.016,
                tail=0.29,
            ),
            -20 - j * 0.8,
            echo=1.8,
        )
    add(
        0.82,
        src("lights", 0.304, 1.241, speed=1.015, hi=3700, fade=0.12, tail=0.4),
        -30,
    )
    save("goodnight")
    # Fifty Lights. Let the sound travel all the way around.
    section(2.15)
    add(0.006, src("lamplight", 0, 0.124, fade=0.001), -9)
    for j, speed in enumerate([0.54, 0.675, 0.81, 1.08, 1.35]):
        add(
            0.081 + j * 0.327,
            src("lamplight", 0.65, 1.705, speed=speed * 0.73, hi=4500),
            -13.5 - j * 0.47,
            echo=0.92,
        )
    save("lamplight")
    # Last bag catches the light at 1.5 s.
    section(2.15)
    add(0.016, src("cabinet", 0, 0.918, speed=1.16, hi=5300, tail=0.14), -13)
    add(0.39, src("rustle", 0.134, 1.29, fade=0.11, tail=0.22, hi=5500), -16)
    add(1.469, src("lamplight", 0.647, 1.525, speed=0.68, hi=5700), -11, echo=0.82)
    save("cabinet")
    # Postmark. One soft paper movement, one clear strike.
    section(1.20)
    add(0.00, src("fold", 0.266, 0.581, speed=1.51, hi=5700, tail=0.075), -15)
    add(0.189, src("stamp", 0.077, 0.53, speed=1.015, lo=115, hi=5800), -7)
    save("postmark")
    # Single cup case.
    section()
    add(0, src("firstShift", 0, 1.074, tail=0.067), -8)
    add(0.841, src("purr", 0.082, 0.82, lo=125, hi=1900, fade=0.18, tail=0.23), -19)
    save("singleCup")

    # Valve and release.
    section()
    add(0.008, src("pin", 0, 0.154, speed=0.85, hi=5100), -9)
    add(0.05, src("decant", 0.053, 1.68, speed=1.1, fade=0.042, tail=0.29), -8)
    save("valve")
    section()
    add(0.0, src("grind", 0.18, 0.44, speed=0.86, hi=3300), -15)
    add(0.178, src("cupSizes", 0.986, 1.334, speed=0.77, hi=3400), -11)
    add(
        0.226,
        src("frenchPress", 0.26, 1.6, speed=1.03, fade=0.09, hi=5400, tail=0.24),
        -8,
    )
    save("gate")

    # The perforation opens in 620 ms. Leave space for a Gold reveal.
    section(1.38)
    add(0.012, src("airMail", 0, 0.336, speed=0.98, hi=6700), -9)
    add(0.231, src("fold", 0.415, 0.857, speed=1.05, hi=6200), -12)
    add(0.485, src("purr", 0.245, 1.108, fade=0.13, tail=0.155), -17)
    save("letter")

    # The artwork begins moving at 157 ms. Put the impact at 240 ms.
    section(0.79)
    add(0.172, src("stamp", 0, 0.594, tail=0.11), -7)
    save("stamp")

    # Wind the key as the globe appears. Let the last note ring over the stars.
    section(1.34)
    for j, at in enumerate([0.0, 0.105, 0.186, 0.249]):
        add(at, src("tick", 0.0, 0.113, speed=0.86 + j * 0.09, hi=4200), -17 + j)
    add(0.086, src("sunCrown", 0.51, 1.65, speed=1.03, fade=0.12, tail=0.36), -16)
    add(0.322, src("gold", 0.0, 1.23, speed=1.26, tail=0.32), -12, echo=0.58)
    save("globe")

    # The 730 ms turn coasts to a stop, then catches in the next notch.
    section(0.73)
    add(0, src("grind", 0.44, 1.08, speed=1.16, hi=3500, tail=0.19), -15)
    for j, at in enumerate([0.018, 0.082, 0.166, 0.28, 0.427]):
        add(at, src("tick", 0.0, 0.115, speed=1.42 - j * 0.12, hi=4700), -12 - j)
    add(0.544, src("pin", 0, 0.18, speed=1.08, hi=4900), -9)
    save("spin")
    return output
