#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

OUT_DIR="${OUT_DIR:-/tmp/duo-sim-audit}"
SNAPSHOT_PATH="${SNAPSHOT_PATH:-/tmp/duo-live-snapshot.json}"
DUO_SIM_NAME="${SIM_NAME:-iPhone Duo Audit}"
IPAD_SIM_NAME="${IPAD_SIM_NAME:-iPad 11 Audit}"
BUNDLE_ID="com.rohanpandula.rssscroller"
DERIVED_DATA="${DERIVED_DATA:-/tmp/rss-scroller-duo-sim-dd}"
SKIP_TESTS="${SKIP_TESTS:-0}"
FAST_DUO_ONLY="${FAST_DUO_ONLY:-0}"
SKIP_IPAD="${SKIP_IPAD:-0}"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

if [[ "$SKIP_TESTS" != "1" ]]; then
  echo "==> Running RSSScrollerCore unit tests..."
  (cd Packages/RSSScrollerCore && swift test)
fi

if [[ -n "${RSS_AUDIT_SSH_HOST:-}" ]]; then
  echo "==> Auditing live Tower content (--strict) & exporting snapshot..."
  python3 scripts/audit-live-content.py --ssh-host "$RSS_AUDIT_SSH_HOST" --export-snapshot "$SNAPSHOT_PATH" --strict
elif [[ -f "$SNAPSHOT_PATH" ]]; then
  echo "==> Verifying offline snapshot hygiene (--strict)..."
  python3 scripts/audit-live-content.py --verify-snapshot "$SNAPSHOT_PATH" --strict
else
  echo "ERROR: No snapshot at $SNAPSHOT_PATH and RSS_AUDIT_SSH_HOST is unset." >&2
  exit 1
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

find_sim_udid() {
  local target_name="$1"
  xcrun simctl list devices -j | python3 -c "
import json, sys
data = json.load(sys.stdin)
for rt, devs in data.get('devices', {}).items():
    for d in devs:
        if d.get('name') == '${target_name}' and d.get('isAvailable'):
            print(d['udid'])
            raise SystemExit(0)
print('')
"
}

DUO_UDID="$(find_sim_udid "$DUO_SIM_NAME")"
if [[ -z "$DUO_UDID" ]]; then
  echo "==> Creating '${DUO_SIM_NAME}' (iPhone Duo)..."
  DUO_UDID="$(xcrun simctl create "$DUO_SIM_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo "$IOS_RUNTIME_ID")"
fi
echo "    iPhone Duo UDID: $DUO_UDID"

xcrun simctl boot "$DUO_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$DUO_UDID" -b
xcrun simctl ui "$DUO_UDID" appearance dark || true

echo "==> Building RSSScroller once (Debug, iOS Simulator)..."
xcodebuild \
  -project RSSScroller.xcodeproj \
  -scheme RSSScroller \
  -destination "id=${DUO_UDID}" \
  -configuration Debug \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  build | tail -n 15

APP_PATH="${DERIVED_DATA}/Build/Products/Debug-iphonesimulator/RSSScroller.app"
echo "==> Installing app on ${DUO_SIM_NAME}..."
xcrun simctl install "$DUO_UDID" "$APP_PATH"

DUO_DATA_DIR="$(xcrun simctl get_app_container "$DUO_UDID" "$BUNDLE_ID" data)"
DUO_SNAPSHOT="${DUO_DATA_DIR}/tmp/duo-live-snapshot.json"
DUO_METRICS="${DUO_DATA_DIR}/tmp/duo-audit-metrics.json"
cp "$SNAPSHOT_PATH" "$DUO_SNAPSHOT"
rm -f "$DUO_METRICS"

capture_screen() {
  local udid="$1"
  local snapshot="$2"
  local screen="$3"
  local out_file="$4"
  local display="${5:-}"
  local sleep_secs="${6:-2.8}"
  local extra_probe="${7:-0}"

  xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
  if [[ "$extra_probe" == "1" ]]; then
    SIMCTL_CHILD_RSS_AUDIT_SNAPSHOT="$snapshot" \
    SIMCTL_CHILD_RSS_AUDIT_SCREEN="$screen" \
    SIMCTL_CHILD_RSS_AUDIT_FPS_PROBE=1 \
      xcrun simctl launch "$udid" "$BUNDLE_ID" >/dev/null
  else
    SIMCTL_CHILD_RSS_AUDIT_SNAPSHOT="$snapshot" \
    SIMCTL_CHILD_RSS_AUDIT_SCREEN="$screen" \
      xcrun simctl launch "$udid" "$BUNDLE_ID" >/dev/null
  fi
  sleep "$sleep_secs"
  if [[ -n "$display" ]]; then
    xcrun simctl io "$udid" screenshot --display="$display" "$out_file" >/dev/null
  else
    xcrun simctl io "$udid" screenshot "$out_file" >/dev/null
  fi
  echo "    WROTE ${out_file}"
}

echo "==> Pass 1: iPhone Duo (primary 1398x2034) + content assertions + FPS probe..."
capture_screen "$DUO_UDID" "$DUO_SNAPSHOT" "stream" "${OUT_DIR}/01-duo-stream.png" "primary" "5.0" "1"

if [[ -f "$DUO_METRICS" ]]; then
  python3 - "$DUO_METRICS" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
print("=== Rendered Hygiene & Frame Probe ===")
print(f"  Entries checked : {m.get('entries_count', 0)}")
print(f"  Leaked sponsors : {len(m.get('leaked_sponsors', []))}")
print(f"  Leaked entities : {len(m.get('leaked_entities', []))}")
print(f"  Leaked t.co     : {len(m.get('leaked_tco', []))}")
print(f"  Empty titles    : {len(m.get('empty_titles', []))}")
fp = m.get("fps_probe")
if fp:
    print(
        f"  CADisplayLink   : {fp['avg_fps']} avg fps | "
        f"p95={fp['p95_frame_ms']} ms | max={fp['max_frame_ms']} ms | "
        f"hitches(>20ms)={fp['hitch_count']} ({fp['frame_count']} frames)"
    )
for k in ("leaked_sponsors", "leaked_entities", "leaked_tco", "empty_titles"):
    for item in m.get(k, [])[:5]:
        print(f"    [{k}] {item}")
if any(m.get(k) for k in ("leaked_sponsors", "leaked_entities", "leaked_tco", "empty_titles")):
    raise SystemExit(1)
PY
else
  echo "ERROR: Expected metrics file missing at $DUO_METRICS" >&2
  exit 1
fi

duo_screens=(condensed overview-2 overview-4 overview-6 drawer triage article hn ask-hn x-post x-cluster share-sheet settings-appearance all-done loading)
for i in "${!duo_screens[@]}"; do
  s="${duo_screens[$i]}"
  num=$(printf "%02d" $((i + 2)))
  wait_secs="2.8"
  if [[ "$s" == "settings-appearance" || "$s" == "share-sheet" ]]; then
    wait_secs="4.5"
  fi
  capture_screen "$DUO_UDID" "$DUO_SNAPSHOT" "$s" "${OUT_DIR}/${num}-duo-${s}.png" "primary" "$wait_secs" "0"
done

if [[ "$FAST_DUO_ONLY" != "1" && "$SKIP_IPAD" != "1" ]]; then
  echo "==> Pass 2: iPad Pro 11-inch..."
  IPAD_UDID="$(xcrun simctl list devices -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
cands = []
for rt, devs in data.get("devices", {}).items():
    for d in devs:
        name = d.get("name", "")
        if d.get("isAvailable") and ("iPad Pro 11-inch" in name or "iPad Air 11-inch" in name or name == "iPad 11 Audit"):
            score = (2 if "Pro 11-inch" in name else 1, rt)
            cands.append((score, d["udid"]))
cands.sort(reverse=True)
print(cands[0][1] if cands else "")
')"
  if [[ -z "$IPAD_UDID" ]]; then
    echo "ERROR: No available 11-inch iPad simulator found." >&2
    exit 1
  fi
  echo "    iPad 11 UDID: $IPAD_UDID"
  xcrun simctl boot "$IPAD_UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$IPAD_UDID" -b
  xcrun simctl ui "$IPAD_UDID" appearance dark || true
  xcrun simctl install "$IPAD_UDID" "$APP_PATH"
  IPAD_DATA_DIR="$(xcrun simctl get_app_container "$IPAD_UDID" "$BUNDLE_ID" data)"
  IPAD_SNAPSHOT="${IPAD_DATA_DIR}/tmp/duo-live-snapshot.json"
  cp "$SNAPSHOT_PATH" "$IPAD_SNAPSHOT"
  ipad_screens=(stream overview-2 overview-4 overview-6 condensed hn)
  for i in "${!ipad_screens[@]}"; do
    s="${ipad_screens[$i]}"
    num=$(printf "%02d" $((i + 17)))
    capture_screen "$IPAD_UDID" "$IPAD_SNAPSHOT" "$s" "${OUT_DIR}/${num}-ipad11-${s}.png" "" "3.0" "0"
  done
  xcrun simctl terminate "$IPAD_UDID" "$BUNDLE_ID" 2>/dev/null || true
fi

xcrun simctl terminate "$DUO_UDID" "$BUNDLE_ID" 2>/dev/null || true
echo "==> Done! Screenshots saved in ${OUT_DIR}"
ls -lh "$OUT_DIR"
