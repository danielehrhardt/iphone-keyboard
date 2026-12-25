#!/bin/sh
# Corpora → Umlaut/LanguagePacks/<lang>.umlp. Usage: build.sh <de|en>
# Intermediates go to $CORPORA/work/<lang> (default ~/projects/umlaut-corpora), the tables packc
# reads to Tools/langpack/out/<lang>. SKIP_CLEAN=1 reuses the cleaned text of an earlier run.
set -e
lang=$1
case "$lang" in de|en) ;; *) echo "usage: build.sh <de|en>" >&2; exit 64 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
export CORPORA="${CORPORA:-$HOME/projects/umlaut-corpora}"

"$here/fetch.sh" "$lang"
cargo build --release --quiet --manifest-path "$here/Cargo.toml"
bin="$here/target/release/langpack"
# The benchmark sentences are chosen once, from the first cleaned text, and never trained on.
[ -n "$SKIP_CLEAN" ] || "$bin" clean "$lang"
[ -s "$CORPORA/bench/${lang}_sentences.txt" ] || "$bin" bench "$lang"
"$bin" stats "$lang"
"$bin" vocab "$lang"
[ "$lang" != de ] || "$bin" modifiers "$lang"
"$bin" trim "$lang"
"$bin" ngrams "$lang"
"$bin" lm "$lang"
"$bin" eval "$lang"
mkdir -p "$repo/Umlaut/LanguagePacks"
cd "$repo/UmlautKit"
swift build -c release --product packc
.build/release/packc "$lang" "$here/out/$lang" "$repo/Umlaut/LanguagePacks/.$lang.umlp.new"
mv "$repo/Umlaut/LanguagePacks/.$lang.umlp.new" "$repo/Umlaut/LanguagePacks/$lang.umlp"
python3 "$here/emoji.py" "$CORPORA" "$repo/Umlaut/LanguagePacks"
