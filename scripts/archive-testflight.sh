#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
TARGET_PLATFORM="${TARGET_PLATFORM:-ios}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
ARCHIVE_PATH="${ARCHIVE_PATH:-build/RSSScroller-${TARGET_PLATFORM}.xcarchive}"
EXPORT_PATH="${EXPORT_PATH:-build/TestFlightExport}"
EXPORT_OPTIONS_PATH="build/ExportOptions.plist"

read_team_id() {
  if [[ -n "${TEAM_ID:-}" ]]; then
    echo "$TEAM_ID"
    return
  fi
  if [[ -f Config/Local.xcconfig ]]; then
    awk -F'=' '/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' Config/Local.xcconfig
  fi
}

write_export_options() {
  local team_id="$1"
  mkdir -p "$(dirname "$EXPORT_OPTIONS_PATH")"
  cat > "$EXPORT_OPTIONS_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>upload</string>
	<key>teamID</key>
	<string>${team_id}</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
PLIST
}

echo "==> Generating RSSScroller.xcodeproj..."
xcodegen generate

if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  echo "==> Running core unit tests..."
  (cd Packages/FeedlyClassicCore && swift test)
fi

if [[ "$TARGET_PLATFORM" == "macos" ]]; then
  DEST="platform=macOS"
  PLATFORM_LABEL="macOS"
else
  DEST="generic/platform=iOS"
  PLATFORM_LABEL="iOS / iPhone Duo / iPad"
fi

echo "==> Archiving Release build (${BUILD_NUMBER}) for ${PLATFORM_LABEL}..."
mkdir -p "$(dirname "$ARCHIVE_PATH")"
xcodebuild \
  -project RSSScroller.xcodeproj \
  -scheme RSSScroller \
  -configuration Release \
  -destination "$DEST" \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  clean archive

APP_PATH="$ARCHIVE_PATH/Products/Applications/RSSScroller.app"
echo "==> Verifying signature on $APP_PATH..."
codesign --verify --deep --strict "$APP_PATH"

if [[ "${UPLOAD_TESTFLIGHT:-0}" == "1" ]]; then
  RESOLVED_TEAM_ID="$(read_team_id)"
  if [[ -z "$RESOLVED_TEAM_ID" ]]; then
    echo "ERROR: DEVELOPMENT_TEAM not found in Config/Local.xcconfig or TEAM_ID env var." >&2
    exit 1
  fi
  write_export_options "$RESOLVED_TEAM_ID"
  echo "==> Uploading ${PLATFORM_LABEL} build ${BUILD_NUMBER} to App Store Connect / TestFlight..."
  env PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH" xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_PATH" \
    -exportOptionsPlist "$EXPORT_OPTIONS_PATH" \
    -allowProvisioningUpdates
else
  echo "==> Archive ready at $ARCHIVE_PATH"
  echo "    Upload directly from an unlocked macOS Terminal:"
  echo "    TARGET_PLATFORM=$TARGET_PLATFORM UPLOAD_TESTFLIGHT=1 ./scripts/archive-testflight.sh"
  echo "    Or open Xcode Organizer: open \"$ARCHIVE_PATH\""
fi
