#!/usr/bin/env bash
set -euo pipefail
zero=0000000000000000000000000000000000000000
base='' head=$AFTER sign=''
case "$EVENT" in
  push)
    [[ "$BEFORE" != "$zero" ]] && base=$BEFORE
    sign=signed-only
    [[ "$REF" == refs/heads/dev ]] && sign=testflight
    ;;
  workflow_dispatch)
    case "$DISTRIBUTION" in
      testflight) [[ "$REF" == refs/heads/dev ]] || { echo 'TestFlight only from dev'; exit 1; }
                  sign=testflight ;;
      signed-only) sign=signed-only ;;
      *) echo "Unknown distribution: $DISTRIBUTION"; exit 1 ;;
    esac ;;
esac
build=true
if [[ "$EVENT" == push && "$base" =~ ^[0-9a-f]{40}$ ]]; then
  git init -q "$RUNNER_TEMP/fp"
  if git -C "$RUNNER_TEMP/fp" fetch -q --depth=1 --filter=blob:none "$REPO" "$base" "$head"; then
    a=$(bash .github/typr/fingerprint.sh "$RUNNER_TEMP/fp" "$base")
    b=$(bash .github/typr/fingerprint.sh "$RUNNER_TEMP/fp" "$head")
    [[ "$a" != "$b" ]] || build=false
  else
    echo "::warning::Baseline ${base:0:8} is gone (history rewritten); building."
    base=''
  fi
fi
[[ "$build" == true ]] || sign=''
{
  echo "build=$build"
  echo "sign=$sign"
} >> "$GITHUB_OUTPUT"
{
  echo '### Input routing'
  echo "| | |"; echo "|---|---|"
  echo "| Commit | \`${head:0:8}\` |"
  echo "| Compared with | \`${base:0:8}\` |"
  echo "| App inputs changed | $build |"
  echo "| Signing | ${sign:-nothing} |"
} >> "$GITHUB_STEP_SUMMARY"
