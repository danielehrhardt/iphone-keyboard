#!/bin/sh
# Downloads what build.sh needs into $CORPORA (default ~/projects/umlaut-corpora); files that are
# already there are kept. Usage: fetch.sh <de|en>
set -e
lang=$1
dir=${CORPORA:-$HOME/projects/umlaut-corpora}
mkdir -p "$dir/lists" "$dir/web"
get() { [ -s "$1" ] || { curl -sSL --retry 5 -o "$1.part" "$2" && mv "$1.part" "$1"; }; }

lists="$dir/lists"
dicts=https://raw.githubusercontent.com/LibreOffice/dictionaries/master
get "$lists/cities500.zip" https://download.geonames.org/export/dump/cities500.zip
[ -s "$lists/cities500.txt" ] || unzip -o -q "$lists/cities500.zip" -d "$lists"
case "$lang" in
  de)
    get "$dir/de_subs.txt.gz" https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2024/mono/de.txt.gz
    get "$dir/deu.tatoeba.tsv.bz2" https://downloads.tatoeba.org/exports/per_language/deu/deu_sentences.tsv.bz2
    get "$lists/de_DE.aff" $dicts/de/de_DE_frami.aff
    get "$lists/de_DE.dic" $dicts/de/de_DE_frami.dic
    get "$lists/wortliste.txt" https://raw.githubusercontent.com/davidak/wortliste/master/wortliste.txt
    for i in $(seq 0 39); do
      n=$(printf %05d $i)
      get "$dir/web/c4_de_$n.json.gz" "https://huggingface.co/datasets/allenai/c4/resolve/main/multilingual/c4-de.tfrecord-$n-of-02048.json.gz"
    done
    ;;
  en)
    # The first 2.2 GB of the English file are plenty; the cut gzip tail is ignored.
    [ -s "$dir/en_subs.txt.gz" ] || curl -sSL -r 0-2200000000 -o "$dir/en_subs.txt.gz" https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2024/mono/en.txt.gz
    get "$dir/eng.tatoeba.tsv.bz2" https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2
    get "$lists/en_US.aff" $dicts/en/en_US.aff
    get "$lists/en_US.dic" $dicts/en/en_US.dic
    get "$lists/en_GB.aff" $dicts/en/en_GB.aff
    get "$lists/en_GB.dic" $dicts/en/en_GB.dic
    get "$lists/words_alpha.txt" https://raw.githubusercontent.com/dwyl/english-words/master/words_alpha.txt
    for i in $(seq 0 9); do
      n=$(printf %05d $i)
      get "$dir/web/c4_en_$n.json.gz" "https://huggingface.co/datasets/allenai/c4/resolve/main/en/c4-train.$n-of-01024.json.gz"
    done
    ;;
esac
emoji=https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json
mkdir -p "$dir/emoji"
get "$dir/emoji/emoji-test.txt" https://unicode.org/Public/17.0.0/emoji/emoji-test.txt
for l in de en; do
  get "$dir/emoji/$l.json" $emoji/cldr-annotations-full/annotations/$l/annotations.json
  get "$dir/emoji/${l}_derived.json" $emoji/cldr-annotations-derived-full/annotationsDerived/$l/annotations.json
done
# The German pack filters English words out and the other way round, so both dictionaries are needed.
get "$lists/de_DE.aff" $dicts/de/de_DE_frami.aff
get "$lists/de_DE.dic" $dicts/de/de_DE_frami.dic
get "$lists/en_US.aff" $dicts/en/en_US.aff
get "$lists/en_US.dic" $dicts/en/en_US.dic
get "$lists/en_GB.aff" $dicts/en/en_GB.aff
get "$lists/en_GB.dic" $dicts/en/en_GB.dic
get "$lists/words_alpha.txt" https://raw.githubusercontent.com/dwyl/english-words/master/words_alpha.txt
get "$lists/wortliste.txt" https://raw.githubusercontent.com/davidak/wortliste/master/wortliste.txt
