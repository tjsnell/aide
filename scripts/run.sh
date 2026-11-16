#!/usr/bin/env bash
# Builds dist/Aide.app and launches it. Extra arguments are files/folders to open.
#   scripts/run.sh README.md docs/
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"
if [[ $# -gt 0 ]]; then
    open -a "$ROOT/dist/Aide.app" "$@"
else
    open "$ROOT/dist/Aide.app"
fi
