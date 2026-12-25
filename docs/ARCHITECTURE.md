# Umlaut 2 architecture

Goal: the fastest and most accurate keyboard for people who write German, and German mixed with
English. "Fast" means three things, each with a number we test:

| | Target | v1 |
| --- | --- | --- |
| Engine ready after the keyboard process starts | < 5 ms (memory-mapped, no parsing) | 50 ms on a Mac |
| Main-thread work per key press, everything included (hit target, decode, strip) | p99 < 1 ms on a Mac, < 3 ms on a phone; the strip changes in the same frame as the key | strip follows from a background queue |
| Words a fast, sloppy typist gets right without looking | clearly above v1 | see [BENCHMARKS.md](BENCHMARKS.md) |

## Modules (`UmlautKit`, Swift 6, no UIKit, tested on the Mac)

```
UmlautLayout     key alphabet, layouts, geometry, hit test, tap map
UmlautLanguage   language packs, trigram model, tap decoder, glide decoder, compounds,
                 predictions, personal dictionary, `Typist` (the facade)
UmlautInput      TouchEngine (touches → key events), TextSession (key events → edits)
UmlautServices   settings, clipboard history, AI client
packc            compiles corpus tables into a language pack
```

`Umlaut/` (SwiftUI app) and `UmlautKeyboard/` (UIKit extension) stay thin: they draw what the
modules decide. Everything that can be wrong is testable with `swift test` in seconds.

## Principles

1. **Synchronous.** A key press is decoded, the text edited and the strip updated in one pass on
   the main thread. No queues, no generations, no stale results. That is only possible because the
   work is incremental: each tap extends a beam that already exists.
2. **One noisy-channel model.** What the finger did (touch points) times what the language allows
   (trigram model). Taps, glides, completions, compounds and forgotten spaces are scored in the same
   unit, nats, so they can be compared and mixed.
3. **All enabled languages at once.** Every pack is mapped, candidates compete across languages,
   and the recent words shift the weight. There is no language switch key; the layout (QWERTZ/QWERTY)
   is a separate setting.
4. **Never punish the typist.** An unknown but plausible word (a name, slang) is left alone; a
   correction can be undone with one backspace and is then never made again.
5. **Private.** Nothing leaves the phone unless the user sets up the assistant with their own key. Then
   the panel sends what it is asked to work on, and two switches of their own, off by default, send
   text while typing: each finished sentence, or up to 2,000 characters before the cursor after a pause.

## Language pack (`<lang>.umlp`)

One memory-mapped file, see `PackFormat`, written by `packc` from the tables in
`Tools/langpack/out/<lang>/`:

- `vocab.tsv`: `word, ln P, ln backoff, flags`; the line number (from 0) is the word id. Lines 0–3 are
  `<s>`, `<unk>`, `<num>` and `,`; real words follow, most frequent first. Casings are separate words
  (`sie`, `Sie`). Text is truecased first: the first word of a sentence only keeps its capital if
  it is a noun or a name. Flags: `N` capitalised mid-sentence, `H` can end a compound,
  `X` never suggest, `A` abbreviation.
- `bigrams.tsv`: `id, id, ln P, ln backoff`, sorted by ids. `trigrams.tsv`: `id, id, id, ln P`, sorted;
  its first two ids always exist as a bigram.
- `modifiers.tsv`: `form, ln P`: first parts of German compounds, lowercase, linking letters included
  (`arbeits`, `haus`, `kranken`).

Log-probabilities are natural logarithms.

## Decoding taps

`Typist` keeps a beam over (trie node, language, finished words) for the word being typed and one
snapshot per tap, so backspace is a pop. A tap extends each hypothesis by

- the keys near the touch, cost = squared distance in units of the touch scatter (tap map included);
- a letter the finger skipped, a letter too many, two swapped letters;
- `ue → ü`, `u → ü`, `ss → ß`;
- a compound joint: a modifier ends, a head starts (`Weihnachts|markt`);
- a word joint: the space bar was missed or hit as `v b n m` (`ichbin → ich bin`).

At a separator the best hypothesis replaces the typed text only if it beats it by a margin that was
tuned on simulated typing (`docs/BENCHMARKS.md`): the literal is scored too, by the trigram model when it is a
word, by the character model when it is not.

A function key can have been meant as a letter: a space bar hit instead of `v b n m` joins two words
again, a shift or a second space right before a word is read as the letter next to it if that makes
the better word. The session then takes back what the key did.

Which key a touch belongs to is decided before that, in `KeyboardGeometry`: letters, space, shift, 123,
backspace, period and comma compete by distance and by how likely each of them comes next. A key never
reaches further than a quarter of a key width beyond its own area.

## Decoding glides

`GlideDecoder` searches the trie of every language for the best way to give each letter a place on the
path. A bound on what the rest of the path costs at best cuts off nearly all of it, so there is no list
of candidates to begin with. The bar a word has to pass starts high and comes down until something
does, so most glides are decided after a few hundred steps and only a scribble uses up its budget.
A path that dips into the space bar and comes up again is several words.

ä, ö and ü may be glided over a, o and u, at a price. German compounds nobody listed are searched last:
a first part, a joint, and a noun that can end one. The pack keeps the likeliest first part and the
likeliest ending below every node, which bounds that search like the first one.

The next glide may show that the last one was another word ("Haus wirft in" → "Haus wurde in"). While
nobody has touched the word, `TextSession` keeps its readings; the decoder reads the new path after each
of them and takes the pair that fits best.

A finger that rests on the first letter opens the accent bubble. It still starts a glide when it goes
steeply to another row or far past the bubble's ends; a pick from the bubble moves along its row.

## Editing text

`TextSession` turns key events into edits. `DocumentMirror` is its own copy of the text around the
cursor: reading the host may wait for another process and may still return the text from before
the last key. Reports of the host are matched against the states our own edits went through. Without
a key for 0.3 s the host is read again: a text that is none of our states is right, one of our older
states means that it is busy, and is asked for again until 1.2 s after the last edit. Then the host has
refused the rest, like a field with a maximum length does. iOS shows the keyboard its own edits
right away but does not report them, so before a word is corrected the text is read once more if the last
answer is older than 0.3 s; if the edits are still missing then, the word stays as typed, for the letters
to take away may not be there. A host that never shows any
text is not believed at all. `HostTests` simulates all of them.

An extension only receives touches on pixels it has drawn. The background is therefore not quite
transparent; otherwise every touch between two keys is lost.

## Your words

`PersonalDictionary` lives in the app group, shared by app and extension. What was learned goes into a
small journal, sorted and added up, under a lock held for the write only, and is folded into the main
file when the keyboard goes away. A word counts as used once the next one begins.

Nobody should be able to read a text from these files. What followed a word is written down from its
second use on; before that, and for words the user deleted, there are only keyed hashes with a random
key per installation. Whatever may not be learned (numbers, addresses, likely passwords) also ends the
context of the next word. The key is in the same file: this prevents reading, not testing a guess.

## Clipboard

`ClipboardHistory` is shared the same way, but stays out of backups and can't be read while the phone is
locked; a clip from then is stored after unlocking. `ClipboardFilter` keeps out marked clips, known key
formats, codes of 6 to 8 digits and single tokens that look generated. "sommer2024" looks like
"Windows11" and gets through. In fields for passwords and codes nothing is captured. Only the extension
looks at the pasteboard by itself: within the app, iOS would ask for permission without a visible reason.

## Benchmarks

`docs/BENCHMARKS.md`. Every change to hit test, decoders or packs is judged by them.
