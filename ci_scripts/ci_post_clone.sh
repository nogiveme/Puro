#!/bin/sh
set -eu
python3 "$CI_PRIMARY_REPOSITORY_PATH/Scripts/card_art/configure.py" --from-environment
