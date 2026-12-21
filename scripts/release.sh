#!/usr/bin/env bash
set -euo pipefail

# One-command release script for CapCat (Sparkle 2 + GitHub Releases).
# Usage:
#   ./scripts/release.sh 1.1 2
#   ./scripts/release.sh 1.1 2 "Fix screenshot crash on multi-monitor"
#
# Prerequisites:
#   - Xcode installed (xcodebuild available)
#   - Sparkle 2 SPM package added to CapCat.xcodeproj in Xcode
#   - EdDSA private key in macOS Keychain (already generated via .sparkle/bin/generate_keys)
#   - gh CLI logged in to Krittapony

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <marketing-version> <build-number> [release-notes]"
  echo "Example: $0 1.1 2 \"Bug fixes and improvements\""
  exit 1
fi

VERSION="$1"
BUILD="$2"
NOTES="${3:-CapCat $VERSION (build $BUILD)}"
REPO="Krittapony/CapCat"
TAG="v${VERSION}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodebuild >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
  echo "Error: Xcode is required (xcodebuild not available)."
  echo "Install Xcode from the App Store, then run:"
  echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

if [[ ! -x ".sparkle/bin/generate_appcast" ]]; then
  echo "Downloading Sparkle tools into .sparkle/..."
  mkdir -p .sparkle
  (cd .sparkle && gh release download 2.11.0 --repo sparkle-project/Sparkle -p "Sparkle-2.11.0.tar.xz" --clobber && tar -xf Sparkle-2.11.0.tar.xz bin/generate_keys bin/generate_appcast bin/sign_update && rm -f Sparkle-2.11.0.tar.xz)
fi

# Bump version numbers in project.xcproj
python3 - "$VERSION" "$BUILD" <<'PY'
import re, sys
ver, build = sys.argv[1], sys.argv[2]
path = "CapCat.xcodeproj/project.xcproj"
text = open(path, "r", encoding="utf-8").read()
text = re.sub(r'("MARKETING_VERSION":\s*")[^"]+(")', rf'\g<1>{ver}\2', text)
text = re.sub(r'("CURRENT_PROJECT_VERSION":\s*")[^"]+(")', rf'\g<1>{build}\2', text)
open(path, "w", encoding="utf-8").write(text)
PY

rm -rf dist
mkdir -p dist/archive dist/updates

echo "Building CapCat $VERSION (build $BUILD)..."
xcodebuild archive \
  -project CapCat.xcodeproj \
  -scheme CapCat \
  -configuration Release \
  -archivePath dist/archive/CapCat.xcarchive \
  -allowProvisioningUpdates

APP_PATH="dist/archive/CapCat.xcarchive/Products/Applications/CapCat.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: Built app not found at $APP_PATH"
  exit 1
fi

# Sparkle requires preserving symlinks/metadata — use ditto, not zip
ZIP_NAME="CapCat-${VERSION}.zip"
echo "Packaging dist/updates/${ZIP_NAME}..."
ditto -c -k --keepParent "$APP_PATH" "dist/updates/${ZIP_NAME}"

# Generate signed appcast.xml pointing directly to this GitHub Release's zip asset
echo "Generating signed appcast.xml..."
.sparkle/bin/generate_appcast \
  --download-url-prefix "https://github.com/${REPO}/releases/download/${TAG}/" \
  dist/updates

if [[ ! -f "dist/updates/appcast.xml" ]]; then
  echo "Error: appcast.xml was not generated."
  exit 1
fi

echo "Committing version bump..."
git add CapCat.xcodeproj/project.xcproj
git commit -m "Release ${TAG} (build ${BUILD})" || true
git push origin main

echo "Publishing GitHub Release ${TAG}..."
gh release create "$TAG" \
  "dist/updates/${ZIP_NAME}" \
  "dist/updates/appcast.xml" \
  --repo "$REPO" \
  --title "CapCat ${VERSION}" \
  --notes "$NOTES"

echo "Done! Published https://github.com/${REPO}/releases/tag/${TAG}"
echo "Feed URL: https://github.com/${REPO}/releases/latest/download/appcast.xml"
