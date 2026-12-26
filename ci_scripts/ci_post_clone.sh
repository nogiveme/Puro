#!/bin/sh
set -eu
if [ -n "${PURO_CARD_PACK_URL:-}${PURO_CARD_PACK_SHA256:-}" ]; then
    python3 "$CI_PRIMARY_REPOSITORY_PATH/Scripts/card_art/stage.py"
fi
