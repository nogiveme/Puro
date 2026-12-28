#!/bin/sh
set -eu
python3 "$CI_PRIMARY_REPOSITORY_PATH/Scripts/check-typography.py"
python3 "$CI_PRIMARY_REPOSITORY_PATH/ci_scripts/configure.py" --from-environment
