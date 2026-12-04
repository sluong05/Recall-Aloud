#!/usr/bin/env bash
# Builds dist/recall_aloud.ankiaddon. Install it in Anki: Tools > Add-ons > Install from file.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/sync-web.sh
mkdir -p dist
rm -f dist/recall_aloud.ankiaddon
(cd anki-addon/recall_aloud && zip -qr ../../dist/recall_aloud.ankiaddon . -x '__pycache__/*' '*.pyc' '.DS_Store')
echo "Built dist/recall_aloud.ankiaddon"
