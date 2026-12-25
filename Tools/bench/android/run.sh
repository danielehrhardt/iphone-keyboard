#!/bin/zsh
# run.sh <emulator> <keyboard> <set>…: types the sets on the keyboard that is on, and scores them.
# Needs <set>.taps (make_ui_taps.py) or <set>-glides (glides.py) in this folder, keys/<keyboard>.keys
# with the key centres in pixels, and out/typer.apk installed. Switch every other keyboard off with
# `pm disable-user` first: the globe is close to the keys.
cd ${0:A:h}; e=$1 k=$2; shift 2
D=/sdcard/Android/data/de.codext.typer/files
keyboard() { adb -s $e shell settings get secure default_input_method; }
on=$(keyboard)
adb -s $e shell mkdir -p $D; adb -s $e push keys/$k.keys $D/ >/dev/null
for s in "$@"; do
  adb -s $e push $([[ $s == *glides ]] && echo $s || echo $s.taps) $D/ >/dev/null
  adb -s $e shell am instrument -w -e set $s -e keyboard $k de.codext.typer/.Typer
  adb -s $e pull $D/$s.$k . >/dev/null && python3 ../score.py $s.$k
  [[ $(keyboard) == $on ]] || { echo "the keyboard changed: $on is off"; exit 1; }
done
