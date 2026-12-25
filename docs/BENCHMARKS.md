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

Top suggestion right, for glides of people (sessions of the open data set at swipe.futo.org that were
not tuned on) and for simulated ones in running text:

| | Version 1 | Version 2 |
| --- | --- | --- |
| people, German words | 83.5 % | 93.7 % |
| people, English words | 85.2 % | 93.9 % |
| simulated text, German | 96.2 % | 97.8 % |
| simulated text, German, sloppy | 89.0 % | 95.0 % |
| simulated text, English | 94.9 % | 97.7 % |
| simulated text, English, sloppy | 87.8 % | 94.8 % |

Several words in one glide over the space bar: the whole phrase is right in 90 % of simulated glides.
A glide takes 0.1 to 0.3 ms to decode, a phrase 2 to 3 ms.

## Run it

```sh
# touches → text → score
cd UmlautKit && swift build -c release --product typebench
.build/release/typebench touches.tsv typed.tsv ../Umlaut/LanguagePacks/de.umlp
python3 ../Tools/bench/score.py typed.tsv

# on the screen: write /tmp/keyboard-bench/<name>.taps with Tools/bench/make_ui_taps.py, then
xcodebuild test … -only-testing:UmlautUITests/KeyboardComparisonUITests
```

`Tools/bench/make_taps.py` makes the touches from a list of sentences. The sentences come from
subtitles, Tatoeba and the web and are left out of everything the language packs are built from.
