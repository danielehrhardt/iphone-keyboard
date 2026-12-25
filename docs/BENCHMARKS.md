# How well Umlaut types

All numbers are for text nobody tuned on. "Words right" is the share of the intended words that end
up in the text exactly, whatever the fingers did.

## The same touches on Apple's keyboard and on Umlaut

`KeyboardComparisonUITests` types German sentences on the screen of an iPhone 17 simulator: touch by
touch, about 12 a second, first on Apple's German keyboard, then on the Umlaut extension. Every touch is a
key plus an offset in key widths, so both keyboards get the same mistakes. Nobody looks at the
suggestions or goes back.

| Touches | Sentences | Apple, words right | Umlaut, words right | Apple, sentences perfect | Umlaut, sentences perfect |
| --- | --- | --- | --- | --- | --- |
| clean | 100 | 94.4 % | 98.5 % | 69 % | 90 % |
| normal | 200 | 90.9 % | 97.2 % | 58 % | 85 % |
| sloppy | 100 | 82.1 % | 93.4 % | 33 % | 67 % |

Both ran on iOS 27.2 with nothing learned yet. A person who uses either for months teaches it words;
that is not in here.

## The same touches on Gboard, HeliBoard and FUTO

Keyboards from the App Store can't be installed in the iPhone simulator, so their Android versions
type instead, in an emulator with Android 17: Gboard 18.0.3, HeliBoard 4.2 and FUTO Keyboard 0.1.30,
all with the German layout with umlaut keys, at their defaults and with nothing learned yet.
`Tools/bench/android` injects the touches of the table above, moved to each keyboard's key centres.

| Words right | Umlaut | Gboard | HeliBoard | FUTO | Apple |
| --- | --- | --- | --- | --- | --- |
| clean | 98.5 % | 94.7 % | 93.2 % | 93.2 % | 94.4 % |
| normal | 97.2 % | 94.1 % | 81.9 % | 82.8 % | 90.9 % |
| sloppy | 93.4 % | 91.2 % | 64.6 % | 66.0 % | 82.1 % |

| Sentences perfect | Umlaut | Gboard | HeliBoard | FUTO | Apple |
| --- | --- | --- | --- | --- | --- |
| clean | 90 % | 67 % | 64 % | 64 % | 69 % |
| normal | 85 % | 66 % | 36 % | 35 % | 58 % |
| sloppy | 67 % | 54 % | 12 % | 13 % | 33 % |

The touches are simulated, and Umlaut's weights were tuned on other sentences typed by the same
simulated hand.

Glides come from people: 116 whole sentences (1,096 words) of the open data set at swipe.futo.org,
none left out for being hard, from sessions Umlaut wasn't tuned on. They read like an encyclopedia,
full of names and long compounds. HeliBoard can't glide without a library of Google's.

| Glides of people, on the screen | Umlaut | Gboard | FUTO |
| --- | --- | --- | --- |
| words right | 86.9 % | 83.5 % | 79.5 % |
| sentences perfect | 33 % | 22 % | 16 % |

The lead over Gboard is 3.4 points. Drawing the sentences again and again, it lies between 1.0 and 5.8
in 95 % of the draws (`certain.py`).

What this doesn't show: Gboard for the iPhone is another program than Gboard for Android and may do
better or worse. SwiftKey is missing, because it only comes with a store account. Apple's keyboard
loses the start of quick glides in the simulator, so there is no fair number for it.

## Response

`Tools/bench/iphone` types on any keyboard of an iPhone or a simulator. A second finger touches a
plain view at the same moment as the key, so the touch and the change of the text are measured by the
same clock. Simulator on an M-series Mac, three rounds each, one after the other:

| | Umlaut | Apple |
| --- | --- | --- |
| from lifting the finger to the letter in the text, median of 204 | 16.5 ms | 19.4 ms |
| 90 % are faster than | 22.3 ms | 26.4 ms |
| from the tap into the field to the first letter, median of 36 | 224 ms | 235 ms |

The last line is only exact to about 33 ms, the pace of the tapping finger: no difference to speak of.

## Against version 1

`typebench` replays about 10,600 German and 11,000 English words per row without a screen: hit test,
decoder, text session, everything but drawing. Version 1 got the same touches.

| | Version 1 | Version 2 | Version 2, both languages on |
| --- | --- | --- | --- |
| German, clean | 93.9 % | 98.3 % | 98.3 % |
| German, normal | 88.5 % | 96.5 % | 96.5 % |
| German, sloppy | 75.1 % | 92.4 % | 92.2 % |
| English, clean | 94.1 % | 98.3 % | 98.2 % |
| English, normal | 88.3 % | 97.3 % | 97.2 % |
| English, sloppy | 75.8 % | 93.5 % | 93.4 % |

The three levels differ in how far the touches scatter around the middle of the key: hardly at all
(0.06 key widths), like someone in a hurry (0.25 sideways, 0.32 up and down) and badly (0.33 and 0.42).
In all of them 1 % of the letters are skipped, 0.5 % doubled, 0.8 % swapped with the next one, and
0.7 % of the spaces are missed.

## Speed

On an M-series Mac, one thread, per key press, from the touch to the finished suggestions:

| | Version 1 | Version 2 |
| --- | --- | --- |
| mean | 0.5 ms | 0.04 ms |
| 99 % are faster than | 1.6 ms | 0.1 ms |
| slowest of about 60,000 | 3 to 9 ms | 0.6 ms |
| dictionary ready after | 50 ms | 1 ms |

The extension uses 32 to 37 MB in the simulator while typing; the word lists are mapped, not loaded.

## Glides

Top suggestion right, for glides of people (words the dictionary has, from sessions of the open data
set at swipe.futo.org that were not tuned on) and for simulated ones in running text:

| | Version 1 | Version 2 |
| --- | --- | --- |
| people, German words | 83.5 % | 93.7 % |
| people, English words | 85.2 % | 93.9 % |
| simulated text, German | 96.2 % | 98.0 % |
| simulated text, German, sloppy | 89.0 % | 95.3 % |
| simulated text, English | 94.9 % | 97.5 % |
| simulated text, English, sloppy | 87.8 % | 94.8 % |

Counting every German word, also those no dictionary lists, 90.5 % of 2,376 glides are right. It was
87.6 % before compounds were put together from their parts and ä, ö and ü could be glided over a, o
and u. In sentences, the next word helps with the one before: on 12,000 simulated words that were used
for tuning, it takes away 18 % of the mistakes.

Several words in one glide over the space bar: the whole phrase is right in 90 % of simulated German
glides and 89 % of English ones. A glide takes 0.1 to 0.4 ms to decode, a phrase about 4 ms, the
slowest about 10 ms.

## Run it

```sh
# touches → text → score
cd UmlautKit && swift build -c release --product typebench
.build/release/typebench touches.tsv typed.tsv ../Umlaut/LanguagePacks/de.umlp
python3 ../Tools/bench/score.py typed.tsv

# glides of people: x,y,ms per point, see the script
python3 ../Tools/bench/glides.py <swipe-5 folder> ../Tools/bench/android/keys/umlaut.keys test-glides
.build/release/typebench test-glides glided.tsv ../Umlaut/LanguagePacks/de.umlp

# on the screen: write /tmp/keyboard-bench/<name>.taps with Tools/bench/make_ui_taps.py, then
xcodebuild test … -only-testing:UmlautUITests/KeyboardComparisonUITests

# on any keyboard of an iPhone or a simulator: accuracy, glides, response
Tools/bench/iphone/run.sh <device id> Umlaut

# could a lead be luck?
python3 Tools/bench/certain.py people.Umlaut people.gboard

# on an Android keyboard, with the same .taps files
Tools/bench/android/build.sh && adb install Tools/bench/android/out/typer.apk
Tools/bench/android/run.sh emulator-5554 gboard a-normal
```

`Tools/bench/make_taps.py` makes the touches from a list of sentences. The sentences come from
subtitles, Tatoeba and the web and are left out of everything the language packs are built from.
