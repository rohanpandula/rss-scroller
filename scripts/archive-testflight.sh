#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
TARGET_PLATFORM="${TARGET_PLATFORM:-ios}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
MACOS_BUILD_NUMBER="${MACOS_BUILD_NUMBER:-$((BUILD_NUMBER + 1))}"
CLEAN_ARCHIVE="${CLEAN_ARCHIVE:-0}"
RUN_DUO_AUDIT="${RUN_DUO_AUDIT:-0}"
START_EPOCH="$(date +%s)"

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
  local out_path="$2"
  mkdir -p "$(dirname "$out_path")"
  cat > "$out_path" <<PLIST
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

archive_and_export() {
  local plat="$1"
  local build_num="$2"
  local archive_path="${ARCHIVE_PATH_OVERRIDE:-build/RSSScroller-${plat}.xcarchive}"
  local export_path="build/TestFlightExport-${plat}"
  local export_options_path="build/ExportOptions-${plat}.plist"
  local dd_path="build/DerivedData-${plat}"
  local spm_path="build/SourcePackages-${plat}"
  local dest label

  if [[ "$plat" == "macos" ]]; then
    dest="platform=macOS"
    label="macOS"
  else
    dest="generic/platform=iOS"
    label="iOS / iPhone Duo / iPad"
  fi

  local actions=(archive)
  if [[ "$CLEAN_ARCHIVE" == "1" ]]; then
    actions=(clean archive)
  fi

  echo "==> [${plat}] Archiving Release build (${build_num}) for ${label} (clean=${CLEAN_ARCHIVE})..."
  mkdir -p "$(dirname "$archive_path")" "$dd_path" "$spm_path"
  xcodebuild \
    -project RSSScroller.xcodeproj \
    -scheme RSSScroller \
    -configuration Release \
    -destination "$dest" \
    -derivedDataPath "$dd_path" \
    -clonedSourcePackagesDirPath "$spm_path" \
    -archivePath "$archive_path" \
    -allowProvisioningUpdates \
    CURRENT_PROJECT_VERSION="$build_num" \
    "${actions[@]}"

  local app_path="${archive_path}/Products/Applications/RSSScroller.app"
  echo "==> [${plat}] Verifying signature on ${app_path}..."
  codesign --verify --deep --strict "$app_path"

  if [[ "${UPLOAD_TESTFLIGHT:-0}" == "1" ]]; then
    local resolved_team_id
    resolved_team_id="$(read_team_id)"
    if [[ -z "$resolved_team_id" ]]; then
      echo "ERROR: DEVELOPMENT_TEAM not found in Config/Local.xcconfig or TEAM_ID env var." >&2
      exit 1
    fi
    write_export_options "$resolved_team_id" "$export_options_path"
    echo "==> [${plat}] Uploading ${label} build ${build_num} to App Store Connect / TestFlight..."
    env PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH" xcodebuild \
      -exportArchive \
      -archivePath "$archive_path" \
      -exportPath "$export_path" \
      -exportOptionsPlist "$export_options_path" \
      -allowProvisioningUpdates
  else
    echo "==> [${plat}] Archive ready at ${archive_path}"
  fi
}

echo "==> Generating RSSScroller.xcodeproj..."
xcodegen generate

if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  echo "==> Running core unit tests..."
  (cd Packages/RSSScrollerCore && swift test)
fi

if [[ "$RUN_DUO_AUDIT" == "1" ]]; then
  echo "==> Running pre-ship iPhone Duo + iPad 11 E2E audit..."
  SKIP_TESTS=1 bash scripts/duo-e2e-audit.sh
fi

mkdir -p build
if [[ "$TARGET_PLATFORM" == "both" ]]; then
  echo "==> Running parallel iOS (${BUILD_NUMBER}) + macOS (${MACOS_BUILD_NUMBER}) archives..."
  ios_log="build/archive-ios.log"
  mac_log="build/archive-macos.log"
  (archive_and_export ios "$BUILD_NUMBER") >"$ios_log" 2>&1 &
  ios_pid=$!
  (archive_and_export macos "$MACOS_BUILD_NUMBER") >"$mac_log" 2>&1 &
  mac_pid=$!

  ios_rc=0
  mac_rc=0
  wait "$ios_pid" || ios_rc=$?
  wait "$mac_pid" || mac_rc=$?

  echo "--- iOS summary (rc=${ios_rc}, log=${ios_log}) ---"
  tail -n 12 "$ios_log"
  echo "--- macOS summary (rc=${mac_rc}, log=${mac_log}) ---"
  tail -n 12 "$mac_log"

  if [[ "$ios_rc" -ne 0 || "$mac_rc" -ne 0 ]]; then
    echo "ERROR: Parallel build failed (ios_rc=${ios_rc}, mac_rc=${mac_rc})." >&2
    exit 1
  fi
  echo "==> Both builds finished in $(( $(date +%s) - START_EPOCH ))s (iOS=${BUILD_NUMBER}, macOS=${MACOS_BUILD_NUMBER})"
elif [[ "$TARGET_PLATFORM" == "macos" || "$TARGET_PLATFORM" == "ios" ]]; then
  ARCHIVE_PATH_OVERRIDE="${ARCHIVE_PATH:-}" archive_and_export "$TARGET_PLATFORM" "$BUILD_NUMBER"
  echo "==> Done in $(( $(date +%s) - START_EPOCH ))s (${TARGET_PLATFORM}=${BUILD_NUMBER})"
else
  echo "ERROR: TARGET_PLATFORM must be ios, macos, or both (got '${TARGET_PLATFORM}')." >&2
  exit 1
fi
