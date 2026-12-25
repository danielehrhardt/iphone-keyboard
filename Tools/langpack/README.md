# langpack

Builds the language packs `Umlaut/LanguagePacks/{de,en}.umlp` and the emoji tables from public
corpora. The output contract is the section "Language pack" in `docs/ARCHITECTURE.md`.

```sh
Tools/langpack/build.sh de        # or en; about 10 minutes once the corpora are downloaded
python3 Tools/langpack/emoji.py ~/projects/umlaut-corpora Umlaut/LanguagePacks
```

Corpora and intermediates live in `$CORPORA` (default `~/projects/umlaut-corpora`), never in the
repository. `fetch.sh` downloads what is missing. Every step is deterministic: the same inputs
give the same pack.

## Steps (`langpack <step> <lang>`)

| step | does | writes (in `$CORPORA/work/<lang>` unless noted) |
| --- | --- | --- |
| `clean` | subtitles, Tatoeba and web text → one clean sentence per line; noise, other languages, OCR errors and pre-1996 spelling repaired or dropped; every sentence of three or more words whose stable hash % 500 is 0 is held out | `subs/tatoeba/chat/web.txt`, `heldout.*.txt`, `bench/<lang>_heldout.txt` |
| `bench` | ~4,000 natural held-out sentences, once; they stay excluded from training forever | `bench/<lang>_sentences.txt` |
| `stats` | spelling counts mid-sentence and at sentence starts, per source; which word follows each casing; in German, Swiss and ASCII spellings hand their counts to the standard one | `forms.tsv`, `pairs.bin`, `spelling.tsv` |
| `vocab` | every real word: dictionary, typo and other-language checks, casings, flags | `vocab.full.tsv`, `rejected.tsv`, `review.tsv` |
| `modifiers` | splits long nouns into first part + head (German) | `modifiers.tsv`, `heads.txt`, `compounds.txt` |
| `trim` | cuts the list to `VOCAB` words (250k de, 100k en); rare compounds the decoder can build are left out | `vocab.tsv` |
| `ngrams` | truecased trigram counts, web text subsampled to about 100M tokens (`WEB_KEEP`, 0.06 de / 0.12 en) | `ngrams-*.bin` |
| `lm` | interpolated modified Kneser–Ney, backoff form, pruned to `PACK_MB` (27.5 de, 18 en) | `Tools/langpack/out/<lang>/*.tsv` |
| `eval` | perplexity, next-word top-1/top-3, coverage, OOV list, sample predictions | `out/<lang>/eval.txt`, `oov.txt` |

`stats` and `ngrams` write one checkpoint per source, stamped with what they depend on, so an
interrupted run continues where it stopped.

## Model

- Words with inner apostrophes and hyphens, `,` as a token, numbers as `<num>`. Other punctuation
  ends the context; each segment starts at `<s>`.
- Truecasing: a capital at a sentence start is kept only if the word is capitalised mid-sentence.
  Words with both casings (Sie/sie, Essen/essen) are resolved from the word that follows. Title
  lines ("Der Weg Ins Glück") are left out of every count.
- Kneser–Ney with three discounts per order. The first word of a sentence is predicted from the
  bigrams (`<s>`, w); the bigram (`<s>`, `<s>`) exists with backoff 0, so the runtime's history
  `<s> <s>` reaches them.
- Pruning: one threshold on log-likelihood gain per byte (weighted difference against the backoff
  estimate) for bigrams and trigrams together; a bigram that is the context of a kept trigram stays.
  Backoff weights are recomputed after pruning.

## Swiss and ASCII spellings

"Fussball", "Massstab" and "Kuehlschrank" are not words of the pack; what was counted for them goes
to "Fußball", "Maßstab" and "Kühlschrank", also in the n-grams. `spelling.tsv` lists every change.

- A form changes if Hunspell knows the spelling with ß or umlaut, compounds included, and not the
  form itself; or if that spelling is 5× more frequent and built from known parts.
- Masse/Maße, Busse/Buße and Füssen/Füßen are words of their own and stay. A form that only passes
  as a compound by chance (Geld|busse) changes if the other spelling is 3× more frequent.
- `data/de_keep.txt`, the first names and the place names stay as they are.

## Vocabulary rules

A form is a word if Hunspell (de_DE_frami, en_US + en_GB, affixes expanded) knows it in that
casing, or it is on an allowlist (`data/<lang>_allow.txt`, `_names.txt`, `_abbreviations.txt`,
GeoNames places), or it is frequent in both spoken and web text. Then:

- slips are dropped: a form one omission, doubling, swap or neighbouring key away from a word 50×
  more frequent (1000× for forms built by affix rules), unless a dictionary or Tatoeba knows it;
- `data/<lang>_block.txt` (misspellings, apostrophe-less contractions), old spellings and English
  words in German (and the other way round) are dropped, except loanwords;
- short words come from `data/<lang>_short.txt`; three- and four-letter words need more evidence;
- flags: `N` capitalised mid-sentence, `H` noun that ends compounds of five or more modifiers,
  `X` slurs and hard profanity (`data/<lang>_unsuggested.txt`), `A` abbreviations and acronyms.

## Sources and licences

| source | use | licence |
| --- | --- | --- |
| OpenSubtitles v2024 via OPUS (Lison & Tiedemann 2016), mono de/en | spoken text | see opus.nlpl.eu; subtitles from opensubtitles.org |
| Tatoeba sentences (deu, eng) | edited short sentences | CC BY 2.0 FR |
| C4 (allenai/c4): de files 0–39, en files 0–9 | web text for nouns, casing, written German | ODC-BY |
| Hunspell de_DE_frami, en_US, en_GB (LibreOffice dictionaries) | filter only, nothing is copied into the packs | GPL 2 or 3 (de), BSD-like (en_US), LGPL (en_GB) |
| davidak/wortliste, dwyl/english-words | weak evidence for rare words, nothing is copied either | GPL 3 / Unlicense |
| GeoNames cities500 | place names | CC BY 4.0 |
| Unicode emoji-test.txt 17.0, CLDR annotations (cldr-json) | `emoji.tsv` | Unicode License v3 |

The Leipzig Corpora Collection was unreachable while the packs were built; C4 took its place.
