#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${VERSION:-0.1.0}"
ARCHS="${ARCHS:-arm64 x86_64}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/dist}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="$2"
      shift 2
      ;;
    --arch)
      ARCHS="$2"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

echo "==> Building EchoSpool v${VERSION} (${ARCHS})"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

BUILD_ROOT="$(mktemp -d)"
trap 'rm -rf "$BUILD_ROOT"' EXIT

xcodegen generate >/dev/null

# Attempt universal (or requested) Release build
set +e
xcodebuild build \
  -project EchoSpool.xcodeproj \
  -scheme EchoSpool \
  -configuration Release \
  -derivedDataPath "$BUILD_ROOT/DerivedData" \
  ARCHS="$ARCHS" \
  ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO
BUILD_STATUS=$?
set -e

if [[ $BUILD_STATUS -ne 0 ]]; then
  echo "Release build failed for ARCHS='$ARCHS' (exit $BUILD_STATUS)." >&2
  exit $BUILD_STATUS
fi

APP_PATH="$BUILD_ROOT/DerivedData/Build/Products/Release/EchoSpool.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Built EchoSpool.app not found at $APP_PATH" >&2
  exit 1
fi

STAGED_APP="$OUT_DIR/EchoSpool.app"
cp -R "$APP_PATH" "$STAGED_APP"

if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  echo "==> Signing with Developer ID: $SIGNING_IDENTITY"
  codesign --force --deep --options runtime --timestamp \
    --entitlements Resources/EchoSpool.entitlements \
    --sign "$SIGNING_IDENTITY" \
    "$STAGED_APP"

  if [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    echo "==> Notarizing EchoSpool.app"
    NOTARY_ZIP="$BUILD_ROOT/notary.zip"
    ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$NOTARY_ZIP"
    xcrun notarytool submit "$NOTARY_ZIP" \
      --apple-id "$APPLE_ID" \
      --team-id "$APPLE_TEAM_ID" \
      --password "$APPLE_APP_SPECIFIC_PASSWORD" \
      --wait
    xcrun stapler staple "$STAGED_APP"
  fi
else
  echo "==> Ad-hoc signing EchoSpool.app (set SIGNING_IDENTITY for Developer ID)"
  codesign --force --deep --sign - --entitlements Resources/EchoSpool.entitlements "$STAGED_APP"
fi

ZIP_NAME="EchoSpool-${VERSION}.zip"
ZIP_PATH="$OUT_DIR/$ZIP_NAME"
echo "==> Packaging $ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$ZIP_PATH"

SHA256=$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')
echo "$SHA256  $ZIP_NAME" > "$OUT_DIR/checksums.txt"

echo "✅ Release artifact ready:"
echo "   ZIP:    $ZIP_PATH"
echo "   SHA256: $SHA256"
