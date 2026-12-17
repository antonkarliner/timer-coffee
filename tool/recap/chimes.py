"""Edit the CC0 café recordings into short, local mono effects.

Run python3 tool/recap/chimes.py --download --preview with FFmpeg on PATH.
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
    "toast": (-25, [clip(835819, .444, .67, speed=.92)]),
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
    for name, (level, layers) in CUTS.items():
        samples = render(paths, layers, level)
        write(ROOT / "assets" / "recap26" / f"{name}.wav", samples)
        print(f"{len(reel)/RATE:5.2f}s  {name:9s}  {len(samples)/RATE:.2f}s")
        reel.extend(samples)
        reel.extend([0] * round(.30 * RATE))
    if args.preview:
        write(ROOT / "artifacts" / "cafe-sounds-v2.wav", reel)


if __name__ == "__main__":
    main()
