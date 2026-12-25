# Umlaut – die deutsche Swipe-Tastatur für iOS

An iOS keyboard for people who write German, and German mixed with English: tap or glide, both
languages at once, corrections that know the sentence, everything on the phone.

![The start page while typing, a glide, dark mode, the emoji panel, the typing test and the map of touches](docs/images/iphone.jpg)

```
Umlaut/            SwiftUI app: introduction, a field to try it, typing test, settings
UmlautKeyboard/    the keyboard extension (UIKit): keys, strip, panels, what ties them together
UmlautKit/         Swift package without UIKit: layouts, language engine, touches, text, services
Harness/           a design playground that shows the keyboard views without app or extension
Tools/langpack/    corpora → language packs and emoji tables
Tools/bench/       simulated touches and their scoring
project.yml        project definition for xcodegen
docs/              ARCHITECTURE.md (how it works and why), BENCHMARKS.md (how well)
```

## Build

```sh
brew install xcodegen
xcodegen generate
open Umlaut.xcodeproj            # scheme "Umlaut"; then switch the keyboard on in the iOS settings
```

The language packs in `Umlaut/LanguagePacks` are built by `Tools/langpack` and checked in.

## Test

```sh
cd UmlautKit && swift test       # the engine, touches, text editing: seconds, on the Mac
```

```sh
xcodebuild test -project Umlaut.xcodeproj -scheme Umlaut -destination 'platform=iOS Simulator,name=iPhone 17'
```

The UI tests type on the real keyboard, inside the app and as the system extension (run
`EnableKeyboardUITests` once per simulator first). Pictures go to `/tmp/umlaut-ui`.
`KeyboardComparisonUITests` types the same touches on Apple's keyboard and on Umlaut, see
[docs/BENCHMARKS.md](docs/BENCHMARKS.md).

`scripts/install_device.sh` puts a build on a connected iPhone.

## What it does

- **Tap.** Every touch counts with its place, not just as a letter. The word being typed is compared
  with every language that is on, with the two words before it, with your own words, and with
  compounds nobody listed (`Weihnachtsmarktstand`). Forgotten, doubled, swapped and missed letters,
  a missed or a wrong space, `ue` for `ü`, `ss` for `ß`. One backspace takes a correction back, and it
  is not made again.
- **Keys that grow.** The areas around the keys follow what is likely to come next; the drawn keys
  never move. Inside a word shift, period and space give way to the letters next to them.
- **Glide.** One word per glide, or several over the space bar.
- **Both languages at once.** No switching; the layout (QWERTZ or QWERTY) is a setting of its own.
- **Your words.** Learned after two uses, names from the contacts, text shortcuts, the text
  replacements of iOS. Where your fingers land is learned too ("Trefferbild").
- **Clipboard history**, emoji with German and English search, a split layout on the iPhone Duo.
- **Assistant**, off by default and only with your own API key (Anthropic, OpenAI, Google): correct,
  rephrase, continue, translate, reply. There is no Umlaut server.

## Privacy

Typing, learning and predicting happen on the phone. "Full Access" is needed for haptics, for the
clipboard and to share settings and learned words with the app. Text only leaves the phone when you
use the assistant, to the provider whose key you entered; two switches, off by default, let it read
along while you type.

## Rights

The code has no open-source licence, all rights reserved. [NOTICES](NOTICES) has the notices for the data in it; the app shows the same file.
