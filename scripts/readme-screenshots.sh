#!/bin/zsh
# Regenerates the README screenshots: the Debug app draws its popover with sample data
# (no hardware, nothing personal) in light and dark, then frame_screenshots.py adds rounded
# corners, edge, shadow and background. Output: docs/images/screenshots/.
set -euo pipefail
cd "${0:A:h}/.."
scripts/build.sh >/dev/null
RAW=$(mktemp -d)
"build/DerivedData/Build/Products/Debug/Ducky.app/Contents/MacOS/Ducky" --export-readme-screenshots "$RAW"
mkdir -p docs/images/screenshots
python3 scripts/frame_screenshots.py "$RAW" docs/images/screenshots
rm -rf "$RAW"
