#!/usr/bin/env bash
# Builds an unsigned arm64 iPadOS InkDraw.ipa for AltStore / SideStore.
#
# Pipeline:
#   1. Regenerate InkDraw.xcodeproj with XcodeGen
#   2. Build InkDraw.app for generic iOS device (arm64, unsigned, without paid-only iCloud entitlements)
#   3. Verify thin arm64 device Mach-O slice, Info.plist, and Metal shader library
#   4. Strip signing residue, stage Payload/, and zip into build/InkDraw.ipa
#
# Usage: scripts/build-ipa.sh [--release|--debug] [--with-entitlements] [--output <path>]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="$ROOT/build/DerivedData"

CONFIGURATION="Release"
WITH_ENTITLEMENTS=0
OUTPUT_IPA="$ROOT/build/InkDraw.ipa"
OUTPUT_SPECIFIED=0

usage() {
  cat <<'EOF'
Usage: scripts/build-ipa.sh [options]

Builds an unsigned arm64 iPadOS InkDraw.ipa ready for AltStore / SideStore.

Options:
  --release             Build Release configuration (default; recommended for 120Hz Metal ink)
  --debug               Build Debug configuration
  --with-entitlements   Keep App/InkDraw.entitlements (requires paid Apple Developer account)
  --output <path>       Output .ipa path (default: build/InkDraw.ipa)
  -h, --help            Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --release)
      CONFIGURATION="Release"
      shift
      ;;
    --debug)
      CONFIGURATION="Debug"
      shift
      ;;
    --with-entitlements)
      WITH_ENTITLEMENTS=1
      shift
      ;;
    --output)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "error: --output requires a path" >&2
        usage >&2
        exit 2
      fi
      OUTPUT_IPA="$2"
      OUTPUT_SPECIFIED=1
      shift 2
      ;;
    --output=*)
      OUTPUT_IPA="${1#--output=}"
      if [[ -z "$OUTPUT_IPA" ]]; then
        echo "error: --output requires a path" >&2
        usage >&2
        exit 2
      fi
      OUTPUT_SPECIFIED=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$OUTPUT_SPECIFIED" -eq 1 && "$OUTPUT_IPA" != /* ]]; then
  OUTPUT_IPA="$PWD/$OUTPUT_IPA"
fi

for tool in xcodegen xcodebuild lipo file zip unzip shasum plutil; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "error: required tool '$tool' not found in PATH" >&2
    exit 1
  fi
done

echo "==> InkDraw unsigned IPA build ($CONFIGURATION, iPadOS device arm64)"

# 1. XcodeGen
echo "==> Generating InkDraw.xcodeproj with XcodeGen"
(
  cd "$ROOT"
  xcodegen generate
)

# 2. xcodebuild (generic iPadOS hardware destination, unsigned)
echo "==> Building InkDraw.app ($CONFIGURATION) for generic iOS device"
XCODE_ARGS=(
  -project "$ROOT/InkDraw.xcodeproj"
  -scheme InkDraw
  -configuration "$CONFIGURATION"
  -sdk iphoneos
  -destination 'generic/platform=iOS'
  -derivedDataPath "$DERIVED_DATA"
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
  CODE_SIGN_IDENTITY=""
  DEVELOPMENT_TEAM=""
  AD_HOC_CODE_SIGNING_ALLOWED=NO
)

if [[ "$WITH_ENTITLEMENTS" -eq 0 ]]; then
  echo "    omitting paid-only iCloud entitlements for free-Apple-ID AltStore/SideStore compatibility"
  XCODE_ARGS+=(CODE_SIGN_ENTITLEMENTS="")
fi

(
  cd "$ROOT"
  xcodebuild build "${XCODE_ARGS[@]}"
)

APP_PATH="$DERIVED_DATA/Build/Products/${CONFIGURATION}-iphoneos/InkDraw.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "error: built app bundle not found at $APP_PATH" >&2
  exit 1
fi

BINARY_PATH="$APP_PATH/InkDraw"
if [[ ! -f "$BINARY_PATH" ]]; then
  echo "error: built executable not found at $BINARY_PATH" >&2
  exit 1
fi

# 3. Verify device Mach-O architecture, Info.plist, and Metal shaders
echo "==> Verifying InkDraw.app"
FILE_INFO="$(file "$BINARY_PATH")"
LIPO_INFO="$(lipo -info "$BINARY_PATH")"
ARCHS="$(lipo -archs "$BINARY_PATH")"
echo "    file: $FILE_INFO"
echo "    lipo: $LIPO_INFO"

if ! grep -qw "arm64" <<<"$ARCHS"; then
  echo "error: built executable is not arm64 (architectures: $ARCHS)" >&2
  exit 1
fi
if grep -q "arm64e" <<<"$ARCHS"; then
  echo "error: unexpected arm64e slice in device binary (architectures: $ARCHS)" >&2
  exit 1
fi
if [[ "$(tr ' ' '\n' <<<"$ARCHS" | grep -c '^arm64$')" -ne 1 ]]; then
  echo "error: expected a thin arm64 device slice, got: $ARCHS" >&2
  exit 1
fi
echo "    verified: thin arm64 iOS device Mach-O"

PLIST_PATH="$APP_PATH/Info.plist"
if [[ ! -f "$PLIST_PATH" ]]; then
  echo "error: built Info.plist not found at $PLIST_PATH" >&2
  exit 1
fi
plutil -lint "$PLIST_PATH" >/dev/null

if [[ ! -f "$APP_PATH/default.metallib" ]]; then
  echo "error: default.metallib missing from InkDraw.app" >&2
  exit 1
fi
echo "    verified: Info.plist and default.metallib present"

# Remove any code-signing residue (unsigned IPA for AltStore / SideStore).
rm -rf "$APP_PATH/_CodeSignature"
find "$APP_PATH" -type d -name "_CodeSignature" -prune -exec rm -rf {} + 2>/dev/null || true

# 4. Stage Payload/ and zip
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/inkdraw-ipa.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT
mkdir -p "$STAGE_DIR/Payload"
cp -R "$APP_PATH" "$STAGE_DIR/Payload/InkDraw.app"

OUTPUT_DIR="$(dirname "$OUTPUT_IPA")"
mkdir -p "$OUTPUT_DIR"
rm -f "$OUTPUT_IPA"

echo "==> Packaging $(basename "$OUTPUT_IPA")"
(
  cd "$STAGE_DIR"
  zip -qry "$OUTPUT_IPA" Payload
)

IPA_LISTING="$(unzip -l "$OUTPUT_IPA")"
if ! grep -F "Payload/InkDraw.app/InkDraw" >/dev/null <<<"$IPA_LISTING"; then
  echo "error: packaged IPA is missing Payload/InkDraw.app/InkDraw" >&2
  exit 1
fi
if ! unzip -tq "$OUTPUT_IPA" >/dev/null; then
  echo "error: packaged IPA failed zip integrity test" >&2
  exit 1
fi

HUMAN_SIZE="$(du -h "$OUTPUT_IPA" | awk '{print $1}')"
BYTE_SIZE="$(stat -f%z "$OUTPUT_IPA")"
SHA256="$(shasum -a 256 "$OUTPUT_IPA" | awk '{print $1}')"

echo ""
echo "==> Built unsigned IPA"
echo "    path:   $OUTPUT_IPA"
echo "    size:   $HUMAN_SIZE ($BYTE_SIZE bytes)"
echo "    sha256: $SHA256"
