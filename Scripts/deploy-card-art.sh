#!/usr/bin/env bash
# The deployment environment and credentials stay outside the iOS target.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${PYTHON:-}" && -x local/card-art/r2/bin/python ]]; then
    PYTHON=local/card-art/r2/bin/python
fi
exec "${PYTHON:-python3}" Scripts/card_art/deploy.py "$@"
