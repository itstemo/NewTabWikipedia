#!/bin/bash
# Foundation-only regression suites. No simulator or signing credentials.
set -euo pipefail
cd "$(dirname "$0")/../apps/ios"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
shared=()
for file in Shared/*.swift; do
  if [[ "$file" != Shared/Palette.swift ]]; then shared+=("$file"); fi
done
for suite in Tests/*/main.swift; do
  [[ -f "$suite" ]] || { echo "No Swift suites in this checkout" >&2; exit 1; }
  echo "$suite"
  case "$suite" in
    Tests/Reader/*) sources=(App/ReaderLogic.swift) ;;
    *) sources=("${shared[@]}") ;;
  esac
  swiftc "${sources[@]}" "$suite" -o "$work/test"
  "$work/test"
done
