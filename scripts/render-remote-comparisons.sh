#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../pages/assets/devices"
for name in three-remotes-comparison four-remotes-comparison; do
    rsvg-convert --width 2000 "$name.svg" --output "$name.png"
done
