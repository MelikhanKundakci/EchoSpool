#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE="$ROOT_DIR/Packaging/homebrew/echospool.rb.template"

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <version> <sha256> [output_path]" >&2
  exit 1
fi

VERSION="$1"
SHA256="$2"
OUTPUT_PATH="${3:-}"

RENDERED=$(sed -e "s/{{VERSION}}/$VERSION/g" -e "s/{{SHA256}}/$SHA256/g" "$TEMPLATE")

if [[ -n "$OUTPUT_PATH" ]]; then
  mkdir -p "$(dirname "$OUTPUT_PATH")"
  printf '%s\n' "$RENDERED" > "$OUTPUT_PATH"
  echo "✅ Wrote Homebrew Cask to $OUTPUT_PATH"
else
  printf '%s\n' "$RENDERED"
fi
