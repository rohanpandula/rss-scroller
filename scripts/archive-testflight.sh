#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
TARGET_PLATFORM="${TARGET_PLATFORM:-ios}"
ARCHIVE_PATH="${ARCHIVE_PATH:-build/RSSScroller-${TARGET_PLATFORM}.xcarchive}"
EXPORT_PATH="${EXPORT_PATH:-build/TestFlightExport}"

echo "==> Generating RSSScroller.xcodeproj..."
xcodegen generate

echo "==> Running core unit tests..."
(cd Packages/FeedlyClassicCore && swift test)

if [[ "$TARGET_PLATFORM" == "macos" ]]; then
  echo "==> Building macOS Release archive..."
  mkdir -p "$(dirname "$ARCHIVE_PATH")"
  xcodebuild \
    -project RSSScroller.xcodeproj \
    -scheme RSSScroller \
    -configuration Release \
    -destination 'platform=macOS' \
    -archivePath "$ARCHIVE_PATH" \
    clean archive
  echo "==> macOS archive ready at $ARCHIVE_PATH"
  exit 0
fi

echo "==> Archiving Release build for iOS / iPhone Duo / iPad..."
mkdir -p "$(dirname "$ARCHIVE_PATH")"
xcodebuild \
  -project RSSScroller.xcodeproj \
  -scheme RSSScroller \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  clean archive

if [[ "${UPLOAD_TESTFLIGHT:-0}" == "1" ]]; then
  echo "==> Uploading to App Store Connect / TestFlight..."
  xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_PATH" \
    -exportOptionsPlist Config/ExportOptions.plist \
    -allowProvisioningUpdates
else
  echo "==> Archive ready at $ARCHIVE_PATH"
  echo "    Upload directly from an unlocked macOS Terminal:"
  echo "    UPLOAD_TESTFLIGHT=1 ./scripts/archive-testflight.sh"
  echo "    Or open Xcode Organizer: open \"$ARCHIVE_PATH\""
fi
