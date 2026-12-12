#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOCS_ASSETS="$ROOT_DIR/docs/assets"

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <raw-recording.mov> [output-prefix]" >&2
  echo "Example: $0 ~/Desktop/EchoSpool-Demo.mov" >&2
  exit 1
fi

INPUT_MOV="$1"
OUT_PREFIX="${2:-$DOCS_ASSETS/demo}"

if [[ ! -f "$INPUT_MOV" ]]; then
  echo "Input file not found: $INPUT_MOV" >&2
  exit 1
fi

if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "ffmpeg not found. Install via: brew install ffmpeg" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_PREFIX")"

echo "==> Generating web-ready MP4 (${OUT_PREFIX}.mp4)"
ffmpeg -nostdin -y -i "$INPUT_MOV" \
  -vf "scale=1280:-2:flags=lanczos" \
  -c:v libx264 -preset slow -crf 22 -pix_fmt yuv420p \
  -movflags +faststart \
  -an \
  "${OUT_PREFIX}.mp4"

echo "==> Generating high-quality palette GIF (${OUT_PREFIX}.gif)"
ffmpeg -nostdin -y -i "$INPUT_MOV" \
  -vf "fps=15,scale=1080:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=192:stats_mode=diff[p];[s1][p]paletteuse=dither=sierra2_4a" \
  -loop 0 \
  "${OUT_PREFIX}.gif"

echo "✅ Optimized media created:"
ls -lh "${OUT_PREFIX}.mp4" "${OUT_PREFIX}.gif"
