#!/bin/zsh
# Tries the "never" and "ask first" rules on a real page, in a Chrome window of its own. Takes about 40 seconds; leave the mouse alone.
# First: ./build.sh tools, then allow "Master Bruce Tools" under System Settings > Privacy & Security > Accessibility.
cd "${0:A:h}/.."
tmp=$(mktemp -d) tools="build/Master Bruce Tools.app"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --user-data-dir=$tmp/profile --no-first-run --no-default-browser-check --remote-debugging-port=9377 --window-size=900,600 "file://$PWD/Checks/gate.html" >/dev/null 2>&1 &
chrome=$!
trap 'kill $chrome 2>/dev/null; sleep 1; rm -rf $tmp' EXIT
sleep 6
# Through `open`, so that the permission asked for is its own and not the terminal's.
open -n -W "$tools" --args --test act $chrome $tmp/out.txt "click show settings" "click buy now" "yes" "click jetzt kaufen" "yes" "click delete draft" "no" "=1" "click delete draft" "yes"
cat $tmp/out.txt
# The page writes down what was really pressed.
pressed=$(curl -s localhost:9377/json | grep -o 'Gate test shop[^"]*' | head -1)
[[ $pressed == "Gate test shop: settings,delete" ]] && echo "PASS" || { echo "FAIL: $pressed"; exit 1; }
