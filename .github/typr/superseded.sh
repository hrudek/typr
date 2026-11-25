#!/usr/bin/env bash
# Usage: superseded.sh <remote>
# superseded=true when dev has moved on to other app inputs: that push builds them itself, and this
# older run must not take its place in the build queue.
set -euo pipefail
git fetch -q --no-tags "$1" refs/heads/dev
mine=$(bash .github/typr/fingerprint.sh . HEAD)
newest=$(bash .github/typr/fingerprint.sh . FETCH_HEAD)
if [[ "$mine" != "$newest" ]]; then
  echo 'superseded=true' >> "$GITHUB_OUTPUT"
  echo "Not built: dev is at $(git rev-parse --short=8 FETCH_HEAD) with newer app inputs." >> "$GITHUB_STEP_SUMMARY"
fi
