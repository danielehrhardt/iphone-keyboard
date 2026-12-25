#!/bin/zsh
# run.sh <simulator or iPhone id> <keyboard as the globe lists it> [test…]: accuracy and speed of a
# keyboard on the screen. sets/ holds <set>.taps (make_ui_taps.py), <set>.glides (glides.py for
# umlaut.keys) and umlaut.keys. LIMIT=20 types only the first sentences of each.
cd ${0:A:h}; id=$1 keyboard=$2; shift 2
xcodegen generate -q
export TEST_RUNNER_KEYBOARD=$keyboard TEST_RUNNER_LIMIT=$LIMIT TEST_RUNNER_PAUSE=$PAUSE TEST_RUNNER_KEYS=$KEYS
mkdir -p out
xcodebuild test -project Typer.xcodeproj -scheme Typer -destination "id=$id" -derivedDataPath out/build \
  ${@/#/-only-testing:TyperUITests/KeyboardTests/} > "out/$keyboard.log" 2>&1
grep -E "error:|TEST SUCCEEDED|TEST FAILED" "out/$keyboard.log" | cut -c1-300
python3 report.py "out/$keyboard.log"
for f in out/*."$keyboard"; do python3 ../score.py "$f"; done
