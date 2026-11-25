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
      simulator) ;;
      testflight) [[ "$REF" == refs/heads/dev ]] || { echo 'TestFlight only from dev'; exit 1; }
                  sign=testflight ;;
      signed-only) sign=signed-only ;;
      *) echo "Unknown distribution: $DISTRIBUTION"; exit 1 ;;
    esac ;;
esac
test=true build=true upstream=true tests=full
if [[ "$EVENT" == push && "$base" =~ ^[0-9a-f]{40}$ ]]; then
  git init -q "$RUNNER_TEMP/fp"
  if git -C "$RUNNER_TEMP/fp" fetch -q --depth=1 --filter=blob:none "$REPO" "$base" "$head"; then
    for mode in app test upstream; do
      a=$(bash .github/typr/fingerprint.sh "$RUNNER_TEMP/fp" "$base" "$mode")
      b=$(bash .github/typr/fingerprint.sh "$RUNNER_TEMP/fp" "$head" "$mode")
      changed=true
      [[ "$a" != "$b" ]] || changed=false
      case "$mode" in app) build=$changed ;; test) test=$changed ;; upstream) upstream=$changed ;; esac
    done
    if [[ "$test" == true && "$upstream" == false ]]; then tests=typr; fi
  else
    echo "::warning::Baseline ${base:0:8} is gone (history rewritten); building and testing everything."
    base=''
  fi
fi
[[ "$build" == true ]] || sign=''
{
  echo "test=$test"
  echo "build=$build"
  echo "sign=$sign"
  echo "tests=$tests"
} >> "$GITHUB_OUTPUT"
{
  echo '### Input routing'
  echo "| | |"; echo "|---|---|"
  echo "| Commit | \`${head:0:8}\` |"
  echo "| Compared with | \`${base:0:8}\` |"
  echo "| Simulator inputs changed | $test |"
  echo "| Simulator tests | $tests |"
  echo "| Release inputs changed | $build |"
  echo "| Release signing mode (device workflow only) | ${sign:-nothing} |"
} >> "$GITHUB_STEP_SUMMARY"
