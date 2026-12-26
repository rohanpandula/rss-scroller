#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

OUT_DIR="${OUT_DIR:-/tmp/duo-sim-audit}"
SNAPSHOT_PATH="${SNAPSHOT_PATH:-/tmp/duo-live-snapshot.json}"
SIM_NAME="${SIM_NAME:-iPhone Duo Audit}"
BUNDLE_ID="com.rohanpandula.rssscroller"
DERIVED_DATA="${DERIVED_DATA:-/tmp/rss-scroller-duo-sim-dd}"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

if [[ -n "${RSS_AUDIT_SSH_HOST:-}" ]]; then
  echo "==> Auditing live Tower content & exporting snapshot..."
  python3 scripts/audit-live-content.py --ssh-host "$RSS_AUDIT_SSH_HOST" --export-snapshot "$SNAPSHOT_PATH"
fi

echo "==> Locating iOS Simulator runtime..."
IOS_RUNTIME_ID="$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
cands = [r for r in data.get("runtimes", []) if r.get("isAvailable") and "iOS" in r.get("name", "")]
cands.sort(key=lambda r: r.get("version", ""), reverse=True)
print(cands[0]["identifier"] if cands else "")
')"
if [[ -z "$IOS_RUNTIME_ID" ]]; then
  echo "ERROR: No available iOS Simulator runtime found. Run: xcodebuild -downloadPlatform iOS" >&2
  exit 1
fi
echo "    Using runtime: $IOS_RUNTIME_ID"

UDID="$(xcrun simctl list devices -j | python3 -c "
import json, sys
data = json.load(sys.stdin)
for rt, devs in data.get('devices', {}).items():
    for d in devs:
        if d.get('name') == '${SIM_NAME}' and d.get('isAvailable'):
            print(d['udid'])
            raise SystemExit(0)
print('')
")"
if [[ -z "$UDID" ]]; then
  echo "==> Creating '${SIM_NAME}' (iPhone Duo)..."
  UDID="$(xcrun simctl create "$SIM_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo "$IOS_RUNTIME_ID")"
fi
echo "    Simulator UDID: $UDID"

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl ui "$UDID" appearance dark || true

echo "==> Building RSSScroller (Debug, iOS Simulator)..."
xcodebuild \
  -project RSSScroller.xcodeproj \
  -scheme RSSScroller \
  -destination "id=${UDID}" \
  -configuration Debug \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  build | tail -n 15

APP_PATH="${DERIVED_DATA}/Build/Products/Debug-iphonesimulator/RSSScroller.app"
echo "==> Installing app on ${SIM_NAME}..."
xcrun simctl install "$UDID" "$APP_PATH"

DATA_DIR="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)"
cp "$SNAPSHOT_PATH" "${DATA_DIR}/tmp/duo-live-snapshot.json"
SIM_SNAPSHOT="${DATA_DIR}/tmp/duo-live-snapshot.json"

screens=(stream condensed drawer triage article hn ask-hn x-post settings)
echo "==> Capturing real iOS 27.1 iPhone Duo screenshots..."
for i in "${!screens[@]}"; do
  s="${screens[$i]}"
  num=$(printf "%02d" $((i + 1)))
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  SIMCTL_CHILD_RSS_AUDIT_SNAPSHOT="$SIM_SNAPSHOT" \
  SIMCTL_CHILD_RSS_AUDIT_SCREEN="$s" \
    xcrun simctl launch "$UDID" "$BUNDLE_ID" >/dev/null
  sleep 2.8
  out_file="${OUT_DIR}/${num}-duo-${s}.png"
  xcrun simctl io "$UDID" screenshot "$out_file" >/dev/null
  echo "    WROTE ${out_file}"
done

xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
echo "==> Done! Screenshots saved in ${OUT_DIR}"
ls -lh "$OUT_DIR"
