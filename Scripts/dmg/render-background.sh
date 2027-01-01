#!/bin/bash
# Draws background.png and background@2x.png from background.svg.
# Needs Google Chrome, and a network connection for the fonts.
set -euo pipefail

cd "$(dirname "$0")"

profile=$(mktemp -d)
trap 'rm -rf "$profile"' EXIT

render() {
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
        --headless=new --user-data-dir="$profile" --hide-scrollbars \
        --window-size=660,420 --force-device-scale-factor="$1" \
        --virtual-time-budget=5000 \
        --screenshot="$PWD/$2" "file://$PWD/background.svg"
}

render 1 background.png
render 2 background@2x.png
