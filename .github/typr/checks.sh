#!/usr/bin/env bash
# Typr's Linux checks (typr-checks.yml, typr-sync.yml). Run from the repository root.
set -euo pipefail

if (( $# )); then
  exec >"$LOGS/$1.log" 2>&1
  case "$1" in
    test*.py) python3 -m unittest discover -s .github/typr/tests -v -p "$1" ;;
    bash-syntax) for script in .github/typr/*.sh; do bash -n "$script"; done ;;
    shellcheck) shellcheck -x -P .github/typr .github/typr/*.sh ;;
    actionlint) go run github.com/rhysd/actionlint/cmd/actionlint@v1.7.11 -color -ignore SC2016 -ignore SC2129 .github/workflows/typr-*.yml ;;
  esac
  touch "$LOGS/$1.ok"
  exit
fi

LOGS=$(mktemp -d)
export LOGS
trap 'rm -rf "$LOGS"' EXIT

tests=(.github/typr/tests/test*.py)
parts=("${tests[@]##*/}" bash-syntax shellcheck actionlint)
printf '%s\0' "${parts[@]}" | xargs -0 -P "$(nproc)" -I{} bash "$0" {} || true

failed=()
for name in "${parts[@]}"; do
  if [[ -e $LOGS/$name.ok ]]; then
    printf '\n== %s\n' "$name"
    cat "$LOGS/$name.log"
  else
    failed+=("$name")
  fi
done
for name in "${failed[@]}"; do
  printf '\n== FAILED: %s\n' "$name"
  cat "$LOGS/$name.log" || true
done
printf '\n%s tests ran in %s files\n' "$(cat "$LOGS"/test*.log | awk '/^Ran [0-9]+ tests? in / { n += $2 } END { print n + 0 }')" "${#tests[@]}"
if (( ${#failed[@]} )); then
  echo "Failed checks: ${failed[*]}"
  exit 1
fi
echo 'All checks passed'
