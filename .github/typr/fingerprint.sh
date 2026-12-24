#!/usr/bin/env bash
# Usage: fingerprint.sh <git-dir> <commit>
# Hash of the inputs of the Typr app at that commit; tests and their fixtures are not part of it.
set -euo pipefail
overlay=(.github/typr/app.json .github/typr/overlay.py .github/typr/rebrand.py .github/typr/wordmark.py .github/typr/wordmark .github/typr/mark.py .github/typr/mark .github/typr/prepare.sh .github/typr/AppIcon.icon)
git -C "$1" ls-tree -rz "$2" -- ios "${overlay[@]}" \
  | while IFS= read -r -d '' entry; do
      path=${entry#*$'\t'}
      case "$path" in
        *.md|ios/docs/*|ios/benchmark/*|ios/ci_scripts/*|ios/appstoreconnect.json|ios/ExportOptions.plist) continue ;;
        ios/HEXMobileTests/*) continue ;;
        ios/scripts/fetch-cleanup-model.sh) ;;
        ios/scripts/*) continue ;;
      esac
      printf '%s\0' "$entry"
    done \
  | git -C "$1" hash-object --stdin
