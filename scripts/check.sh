#!/usr/bin/env bash
# Every check that runs on Linux, before pushing: the core tests, workflow lint and
# script syntax. Only the iPhone app build itself happens on GitHub (.github/workflows/build.yml).
#   SWIFT=/path/to/swift SWIFT_TEST_ARGS="--build-system native" scripts/check.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# shellcheck disable=SC2086 # SWIFT_TEST_ARGS is a list of flags
"${SWIFT:-swift}" test --package-path PhaineinCore ${SWIFT_TEST_ARGS:-}

if shellcheck --version >/dev/null 2>&1; then actionlint; else actionlint -shellcheck=; fi
for script in scripts/*.sh; do bash -n "$script"; done
echo "All checks passed."
