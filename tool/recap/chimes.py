"""Edit the CC0 café recordings into short, local mono effects.

Run python3 tool/recap/chimes.py --download --preview with NumPy and FFmpeg on PATH.
The app only needs the checked-in WAVs. Downloads are opt-in and hash-checked.
"""
import argparse
from array import array
import hashlib
import json
from math import sqrt
from pathlib import Path
import subprocess
import sys
import urllib.request
import wave

from ability_mixes import mixes

ROOT = Path(__file__).resolve().parents[2]
SOURCES = json.loads(Path(__file__).with_name("sound_sources.json").read_text())
RATE = 24000


def source(cache, ref, download):
    info = SOURCES[str(ref)]
    path = cache / f"{ref}.mp3"
    if not path.is_file() and download:
        url = info["asset"]
        if not url.startswith("https://cdn.freesound.org/previews/"):
            raise ValueError(f"Unexpected source for {ref}")
        with urllib.request.urlopen(url, timeout=90) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != info["sha256"]:
            raise ValueError(f"Source changed. Check the audio and CC0 status at {info['page']}")
        path.write_bytes(data)
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != info["sha256"]:
        raise ValueError(f"Missing or changed recording {path}. See {info['page']}")
    return path


def write(path, samples):
    path.parent.mkdir(parents=True, exist_ok=True)
    data = array("h", samples)
    if sys.byteorder == "big":
        data.byteswap()
    with wave.open(str(path), "wb") as track:
        track.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        track.writeframes(data.tobytes())


def render(paths, layers, level):
    mix = []
    for ref, start, duration, offset, db, speed, attack, release, filters in layers:
        effect = (f"aresample={RATE},asetrate={round(RATE * speed)},aresample={RATE},"
                  f"{filters},afade=t=in:d={attack},afade=t=out:st={duration-release}:d={release}")
        raw = subprocess.check_output([
            "ffmpeg", "-v", "error", "-ss", str(start), "-i", str(paths[ref]),
            "-t", str(duration), "-af", effect, "-ac", "1", "-f", "f32le", "pipe:1",
        ])
        take = array("f", raw)
        if sys.byteorder == "big":
            take.byteswap()
        gain = 10 ** (db / 20) / max(map(abs, take))
        index = round(RATE * offset)
        mix.extend([0.] * (index + len(take) - len(mix)))
        for i, x in enumerate(take, index):
            mix[i] += x * gain
    peak = max(map(abs, mix))
    rms = sqrt(sum(x * x for x in mix) / len(mix))
    gain = min(10 ** (level / 20) / rms, 10 ** (-7 / 20) / peak)
    return [round(32767 * x * gain) for x in mix]


def clip(ref, start, duration, *, at=0, db=0, speed=1, fade=.006, tail=.07,
         eq="highpass=f=85,lowpass=f=9800"):
    """Times are in seconds. Duration is after any playback speed change."""
    return ref, start, duration, at, db, speed, fade, tail, eq


# Targets are mono RMS dBFS. The common peak ceiling protects sharp transients.
CUTS = {
    "bell": (-26, [clip(494565, .205, 1.53, speed=.76, tail=.27)]),
    "pour": (-23, [clip(740116, 1.96, 1.94, at=.125, fade=.075, tail=.22,
                            eq="highpass=f=150,lowpass=f=8100")]),
    "paper": (-26, [clip(772976, 1.06, 1.12, speed=1.05, tail=.12)]),
    "purr": (-22, [clip(473696, 8.86, 2.04, fade=.115, tail=.23,
                           eq="highpass=f=70,equalizer=f=290:t=q:w=.65:g=6,lowpass=f=2600")]),
    "toast": (-25, [clip(547489, 4.292, .67, speed=.89, tail=.14,
                         eq="highpass=f=110,lowpass=f=6200"),
                     clip(835819, 1.57, .57, db=-11, speed=.82)]),
    "lights": (-27, [clip(336664, 44.98, 1.98, speed=.62, fade=.032, tail=.48)]),
    "gift": (-26, [clip(716928, .16, .89, speed=.87, fade=.048, tail=.19),
                     clip(614833, 0, 1.04, at=.46, speed=.72, db=-4, fade=.001, tail=.26)]),
    "tear": (-24, [clip(753317, .24, .81, speed=1.23, fade=.024, tail=.11),
                     clip(804974, .29, .59, at=.02, speed=1.44, db=-5, tail=.12)]),
    "turn": (-29, [clip(84322, .21, .53, speed=1.13)]),
    "pin": (-27, [clip(344548, .125, .32, speed=1.25)]),
    "dawn": (-26, [clip(418425, .415, 2.065, fade=.08, tail=.16,
                           eq="highpass=f=430,lowpass=f=8700")]),
    "espresso": (-24, [clip(402845, 20.165, .95, tail=.33, db=-3),
                         clip(402845, 21.82, 1.03, at=.45, fade=.29, tail=.15),
                         clip(832445, 17.443, .65, at=1.37, fade=.02, tail=.13)]),
    "regular": (-25, [clip(848940, .64, .89, speed=.92, tail=.12),
                        clip(460242, 2.842, 1.03, at=.81, speed=.95)]),
    "grind": (-25, [clip(418790, 1.01, 1.55, fade=.055, tail=.23)]),
    "stamp": (-25, [clip(362622, 0, .63, at=.067, speed=.95)]),
    "rustle": (-26, [clip(539319, 1.07, 1.46, speed=1.08, fade=.052, tail=.29)]),
    "tick": (-28, [clip(468081, .17, .99, speed=.81)]),
    "wings": (-27, [clip(240476, .003, .89, speed=.94),
                      clip(418425, .505, .76, at=.28, db=-8, fade=.1, tail=.17)]),
    "gold": (-26, [clip(693351, 0, 1.76, speed=.50, fade=.001, tail=.42),
                    clip(693351, 0, 1.45, at=.19, db=-3, speed=.75, fade=.001, tail=.39),
                    clip(693351, 0, 1.27, at=.36, db=-6, fade=.001, tail=.3)]),
    "foil": (-28, [clip(638697, .05, .72, speed=1.2, db=-5),
                    clip(614833, 0, 1.21, at=.16, speed=.93, fade=.001, tail=.33)]),
    # Back issues. The seal tears first and the signature lands at the reveal.
    "grandPrix": (-25, [clip(804974, .29, .57, speed=1.38, tail=.11),
                         clip(693351, 0, .88, at=.42, db=-4, speed=.60, fade=.001, tail=.30),
                         clip(693351, 0, .87, at=.62, db=-5, speed=.90, fade=.001, tail=.3)]),
    "podium": (-26, [clip(693351, 0, .76, at=.1, db=-4, speed=.5, fade=.001, tail=.25),
                      clip(693351, 0, .70, at=.42, db=-3, speed=.63, fade=.001, tail=.21),
                      clip(693351, 0, 1, at=.78, db=-2, speed=.75, fade=.001, tail=.35),
                      clip(167688, .06, 1.28, at=.66, db=-2, fade=.15, tail=.31),
                      clip(167688, .16, 1.15, at=.76, db=-4, speed=1.13, fade=.17, tail=.31)]),
    "firstShift": (-26, [clip(460242, 2.92, .58, speed=1.04),
                          clip(448084, 0, .76, at=.48, db=-5, speed=.8, tail=.105),
                          clip(460242, 2.96, .72, at=1.06, db=-3, speed=.87)]),
    "airMail": (-25, [clip(740171, .68, .51, speed=.77),
                       clip(240476, .015, .70, at=.34, db=-2, speed=.88),
                       clip(240476, .015, .64, at=.74, db=-7, speed=1.04, tail=.23)]),
    "postmark": (-26, [clip(698199, 1.12, .59, speed=1.04),
                        clip(362622, 0, .66, at=.49, speed=.91)]),
    "delivery": (-25, [clip(472850, 1.43, 1.25, tail=.20),
                        clip(473696, 8.86, 1.25, at=.40, db=-5, fade=.15, tail=.27,
                             eq="highpass=f=70,equalizer=f=290:t=q:w=.65:g=6,lowpass=f=2600")]),
    "slide": (-30, [clip(638697, .035, .36, speed=1.35, fade=.032, tail=.11)]),
    "woodpecker": (-25, [clip(428146, 2.343, 1.28, fade=.046, tail=.29,
                                 eq="highpass=f=340,lowpass=f=5900")]),
    "commute": (-27, [clip(418425, 27.565, 1.71, fade=.045, tail=.19,
                              eq="highpass=f=1200,lowpass=f=8600")]),
    "firstCup": (-27, [clip(564646, .20, 1.40, fade=.08, tail=.15,
                               eq="highpass=f=1300,lowpass=f=7900")]),
    "fineStream": (-24, [clip(181715, 1.49, 1.76, fade=.065, tail=.20,
                                 eq="highpass=f=165,lowpass=f=8200")]),
    "frenchPress": (-24, [clip(553148, 2.446, 1.03, tail=.33),
                            clip(553148, 4.521, 1.15, at=.69, fade=.33, tail=.13)]),
    "moka": (-24, [clip(856759, .015, 1.72, fade=.054, tail=.22,
                           eq="highpass=f=145,equalizer=f=650:t=q:w=.65:g=4,lowpass=f=7100")]),
    "phin": (-26, [clip(181715, 32.065, 1.64, speed=.85, fade=.025, tail=.15,
                           eq="highpass=f=265,lowpass=f=8100")]),
    "owl": (-27, [clip(745208, 5.39, 1.86, fade=.09, tail=.17,
                           eq="highpass=f=225,lowpass=f=1780")]),
    "bike": (-31, [clip(431320, 0, 1.22, fade=.001, tail=.32, speed=.78),
                    clip(431320, 0, 1.25, at=.31, fade=.001, tail=.37, speed=.79, db=-2)]),
    "honey": (-28, [clip(397113, 0.37, 1.48, speed=1.28, fade=.09, tail=.23,
                            eq="highpass=f=220,lowpass=f=3700")]),
    "rain": (-26, [clip(715698, 24.59, 1.88, fade=.14, tail=.28,
                           eq="highpass=f=185,lowpass=f=8450")]),
    "afterRain": (-27, [clip(715698, 3.64, 1.94, db=-3, fade=.08, tail=.35,
                                eq="highpass=f=235,lowpass=f=6400"),
                          clip(418425, 12.35, 1.69, at=.235, fade=.1, tail=.23,
                               eq="highpass=f=1170,lowpass=f=7900")]),
    "fold": (-26, [clip(398896, .041, 1.19, tail=.15,
                           eq="highpass=f=285,lowpass=f=7150")]),
    "crease": (-27, [clip(398896, 4.373, .74, fade=.02, tail=.11,
                             eq="highpass=f=285,lowpass=f=7900"),
                       clip(398896, 6.449, .77, at=.57, fade=.06, tail=.14,
                            eq="highpass=f=260,lowpass=f=7950")]),
    "decant": (-24, [clip(421927, 1.52, 1.87, fade=.055, tail=.23,
                             eq="highpass=f=195,lowpass=f=7900")]),
    "triptych": (-26, [clip(547489, 1.09, .40, speed=.91),
                         clip(547489, 1.58, .48, at=.49, speed=.97, db=-1),
                         clip(547489, 2.17, .34, at=1.00, speed=1.04)]),
    "cupSizes": (-26, [clip(272022, .04, .51, speed=1.22),
                         clip(272022, .05, .86, at=.89, speed=.78)]),
    "spoon": (-26, [clip(494083, .033, 1.49, speed=.91, tail=.165,
                            eq="highpass=f=225,lowpass=f=6650")]),
    "curtains": (-28, [clip(51139, .09, 1.69, speed=.89, tail=.19,
                               eq="highpass=f=180,lowpass=f=5800")]),
    "cabinet": (-26, [clip(364103, .011, 1.34, fade=.043, tail=.22),
                        clip(614833, 0, 1.08, at=.925, speed=.81, db=-5, fade=.002, tail=.29)]),
    "dip": (-26, [clip(390005, .084, 1.58, fade=.04, tail=.20,
                          eq="highpass=f=185,lowpass=f=7200")]),
    "lamplight": (-27, [clip(440498, .377, .32, speed=.91, tail=.09),
                          clip(614833, 0, .94, at=.14, speed=.59, db=-4, fade=.002, tail=.31),
                          clip(614833, 0, .97, at=.34, speed=.74, db=-5, fade=.002, tail=.36),
                          clip(614833, 0, 1.07, at=.51, speed=.89, db=-6, fade=.002, tail=.36),
                          clip(614833, 0, 1.16, at=.66, speed=1.18, db=-7, fade=.002, tail=.46)]),
    "sunCrown": (-27, [clip(436128, .73, 2.04, speed=1.17, fade=.05, tail=.38)]),
    "forest": (-26, [clip(753418, 2.37, 2.04, fade=.14, tail=.29,
                           eq="highpass=f=180,lowpass=f=7400")]),
    "binding": (-25, [clip(433862, 25.96, .77, fade=.02, tail=.16,
                            eq="highpass=f=200,lowpass=f=6100"),
                       clip(677352, 5.79, 1.14, at=.35, speed=.90, tail=.14),
                       clip(433862, 27.64, .48, at=1.37, db=-3, tail=.11,
                            eq="highpass=f=165,lowpass=f=5200")]),
    "lineup": (-28, [clip(468081, .006, 1.31, speed=.87, tail=.09)]),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", action="store_true")
    parser.add_argument("--download", action="store_true")
    parser.add_argument("--cache", type=Path, default=ROOT / "artifacts" / "sound-sources")
    args = parser.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    paths = {int(key): source(args.cache, key, args.download) for key in SOURCES}
    reel = []
    originals = {name: render(paths, layers, level) for name, (level, layers) in CUTS.items()}
    sounds = {name: take for name, take in originals.items() if name not in ("tick", "grind")}
    sounds.update(mixes(originals, RATE))
    for name, samples in sounds.items():
        write(ROOT / "assets" / "recap26" / f"{name}.wav", samples)
        print(f"{len(reel)/RATE:5.2f}s  {name:9s}  {len(samples)/RATE:.2f}s")
        reel.extend(samples)
        reel.extend([0] * round(.30 * RATE))
    if args.preview:
        write(ROOT / "artifacts" / "cafe-sounds-v4.wav", reel)


if __name__ == "__main__":
    main()
