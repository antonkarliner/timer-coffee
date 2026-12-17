# Wild Brews sound credits

The 20 effects below use 24 Freesound recordings. Each recording was listed
under the [CC0 1.0 public domain dedication](https://creativecommons.org/publicdomain/zero/1.0/)
when selected. The links go to the original uploads. We used the high-quality MP3
previews, trimmed and faded them, and adjusted levels, pitch or EQ as needed.
Some effects combine several takes. No audio is fetched by the app.

## Listening order

| Moment | App asset | Original recording and creator |
| --- | --- | --- |
| Café door | `bell.wav` | [Shop door bell.wav by 775noise](https://freesound.org/people/775noise/sounds/494565/) |
| The kettle | `pour.wav` | [pouring boiling water into large cup 1 by FOSSarts](https://freesound.org/people/FOSSarts/sounds/740116/) |
| The receipt | `paper.wav` | [Ticket machine printing a ticket by Licorne_En_Fer](https://freesound.org/people/Licorne_En_Fer/sounds/772976/) |
| Fig | `purr.wav` | [Cat Purring.wav by Joao_Janz](https://freesound.org/people/Joao_Janz/sounds/473696/) |
| The toast | `toast.wav` | [mugs-clinking by BogumilaMerc](https://freesound.org/people/BogumilaMerc/sounds/835819/) |
| Lights | `lights.wav` | [Wind Chimes.wav by MrCisum](https://freesound.org/people/MrCisum/sounds/336664/) |
| Fig’s gift | `gift.wav` | [Paper Bag Crinkle by vhschool2019](https://freesound.org/people/vhschool2019/sounds/716928/) · [2022-01-14-crystal-bell-01.flac by arseniiv](https://freesound.org/people/arseniiv/sounds/614833/) |
| Open the pack | `tear.wav` | [Opening Bag of Chips by HECKFRICKER](https://freesound.org/people/HECKFRICKER/sounds/753317/) · [Paper Tear by filo123](https://freesound.org/people/filo123/sounds/804974/) |
| Turn a card | `turn.wav` | [flipCard.wav by Splashdust](https://freesound.org/people/Splashdust/sounds/84322/) |
| Pin a card | `pin.wav` | [Button.wav by dster777](https://freesound.org/people/dster777/sounds/344548/) |
| Dawn chorus | `dawn.wav` | [Robin singing by naturenotesuk](https://freesound.org/people/naturenotesuk/sounds/418425/) |
| Short shot | `espresso.wav` | [Espresso Machine (Automatic) by BageBoy](https://freesound.org/people/BageBoy/sounds/402845/) · [Nespresso Machine Making Coffee and Coffee Drops by bassimat](https://freesound.org/people/bassimat/sounds/832445/) |
| The Regular | `regular.wav` | [Stirring Cup Of Coffee by IENBA](https://freesound.org/people/IENBA/sounds/848940/) · [Tea cup set down.mp3 by TheHiraHira](https://freesound.org/people/TheHiraHira/sounds/460242/) |
| Grinding | `grind.wav` | [Antique Coffee Grinder With Beans by alexanderdanner](https://freesound.org/people/alexanderdanner/sounds/418790/) |
| Postmark | `stamp.wav` | [Stamp by kermite607](https://freesound.org/people/kermite607/sounds/362622/) |
| Beans | `rustle.wav` | [Pouring Coffee Beans.wav by RobinMetzler](https://freesound.org/people/RobinMetzler/sounds/539319/) |
| Timer | `tick.wav` | [Egg Timer, Ticking, Ringing by Kinoton](https://freesound.org/people/Kinoton/sounds/468081/) |
| Flight | `wings.wav` | [wings.wav by Godowan](https://freesound.org/people/Godowan/sounds/240476/) · [Robin singing by naturenotesuk](https://freesound.org/people/naturenotesuk/sounds/418425/) |
| Gold | `gold.wav` | [Glock-F#3.wav by hollandm](https://freesound.org/people/hollandm/sounds/693351/) |
| Foil | `foil.wav` | [Card.wav by CaptainYulef](https://freesound.org/people/CaptainYulef/sounds/638697/) · [2022-01-14-crystal-bell-01.flac by arseniiv](https://freesound.org/people/arseniiv/sounds/614833/) |

## Rebuild

With Python 3 and FFmpeg on PATH, run from the project root.

```sh
python3 tool/recap/chimes.py --download --preview
```

[The manifest](sound_sources.json) pins each preview by SHA-256.
[The edit list](chimes.py) specifies the cut points and mix. Downloading is
optional once the cache in `artifacts/sound-sources` is populated.
Pass `--cache DIR` to use an existing directory of numbered MP3 files.
If a hash changes, review the recording and its license before updating it.

The renderer writes 24 kHz mono 16-bit PCM files to `assets/recap26`.
The audition reel in `artifacts/cafe-sounds-v2.wav` follows the table above
with 300 ms of silence between effects. Only the individual WAVs ship.
