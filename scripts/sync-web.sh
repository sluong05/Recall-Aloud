#!/usr/bin/env bash
# index.html at the repo root is the one source of truth for the app.
# Run this after editing it to copy it into the Anki add-on and the iOS app.
set -euo pipefail
cd "$(dirname "$0")/.."
cp index.html anki-addon/recall_aloud/web/index.html
mkdir -p ios/RecallAloud/Web
cp index.html ios/RecallAloud/Web/index.html
cp vendor/jszip.min.js vendor/sql-asm.js vendor/fzstd.js \
   vendor/atkinson-400.woff2 vendor/atkinson-700.woff2 vendor/OFL-AtkinsonHyperlegible.txt ios/RecallAloud/Web/
echo "Synced index.html into anki-addon/ and ios/."
