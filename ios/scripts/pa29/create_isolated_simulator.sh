#!/bin/sh
# Creates/boots an isolated iPhone 17e iOS 26.5 simulator for PA-29, erasing ONLY this named
# simulator if runtime stock sample photos are present before seeding, then imports synthetic
# media and verifies the library count. Never touches other simulators (e.g. Personal-PA01-Verify).
# Usage: create_isolated_simulator.sh <sim-name> <media-dir> <expected-photo-count>
set -eu
SIM_NAME="${1:?usage: create_isolated_simulator.sh <sim-name> <media-dir> <expected-photo-count>}"
MEDIA_DIR="${2:?usage: create_isolated_simulator.sh <sim-name> <media-dir> <expected-photo-count>}"
EXPECTED="${3:?usage: create_isolated_simulator.sh <sim-name> <media-dir> <expected-photo-count>}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPhone-17e"
RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-26-5"
BUNDLE_ID="local.personal.app"

UDID=$(xcrun simctl list devices available -j | python3 -c "import sys,json; d=json.load(sys.stdin)['devices']; print(next((dev['udid'] for rt,devs in d.items() for dev in devs if dev['name']=='$SIM_NAME'), ''))")
if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl create "$SIM_NAME" "$DEVICE_TYPE" "$RUNTIME")
  echo "created_simulator name=$SIM_NAME udid=$UDID"
else
  echo "using_existing_simulator name=$SIM_NAME udid=$UDID"
fi
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b

# Wait briefly for Photos daemon to materialize any runtime stock sample assets.
STOCK_COUNT=0
for _ in 1 2 3 4 5; do
  STOCK_COUNT=$("$SCRIPT_DIR/dump_photos_manifest.sh" "$UDID" | awk -F= '/^total_assets=/{print $2}')
  [ "${STOCK_COUNT:-0}" = "0" ] && break
  sleep 2
done
if [ "${STOCK_COUNT:-0}" != "0" ]; then
  echo "stock_assets_detected_before_import=$STOCK_COUNT; erasing only own simulator $SIM_NAME ($UDID)"
  xcrun simctl shutdown "$UDID" 2>/dev/null || true
  xcrun simctl erase "$UDID"
  xcrun simctl boot "$UDID"
  xcrun simctl bootstatus "$UDID" -b
  sleep 2
  AFTER_ERASE=$("$SCRIPT_DIR/dump_photos_manifest.sh" "$UDID" | awk -F= '/^total_assets=/{print $2}')
  echo "stock_assets_after_erase=$AFTER_ERASE"
  if [ "${AFTER_ERASE:-0}" != "0" ]; then
    echo "ERROR: stock assets still present after erase ($AFTER_ERASE)" >&2
    exit 1
  fi
fi

# Import synthetic media in batches (simctl addmedia accepts many paths per call).
find "$MEDIA_DIR" -type f \( -name '*.jpg' -o -name '*.jpeg' -o -name '*.png' \) | sort > /tmp/pa29_addmedia_"$SIM_NAME".list
TOTAL_FILES=$(wc -l < /tmp/pa29_addmedia_"$SIM_NAME".list | tr -d ' ')
echo "importing_files=$TOTAL_FILES from=$MEDIA_DIR"
BATCH=250
CURRENT=0
while [ "$CURRENT" -lt "$TOTAL_FILES" ]; do
  sed -n "$((CURRENT + 1)),$((CURRENT + BATCH))p" /tmp/pa29_addmedia_"$SIM_NAME".list > /tmp/pa29_addmedia_batch.list
  xcrun simctl addmedia "$UDID" $(cat /tmp/pa29_addmedia_batch.list)
  CURRENT=$((CURRENT + BATCH))
  if [ "$CURRENT" -gt "$TOTAL_FILES" ]; then CURRENT=$TOTAL_FILES; fi
  echo "imported_batch_up_to=$CURRENT/$TOTAL_FILES"
done

IMPORTED=0
for _ in $(seq 1 60); do
  IMPORTED=$("$SCRIPT_DIR/dump_photos_manifest.sh" "$UDID" | awk -F= '/^total_assets=/{print $2}')
  if [ "${IMPORTED:-0}" = "$EXPECTED" ]; then break; fi
  sleep 2
done
echo "imported_assets=$IMPORTED expected_assets=$EXPECTED"
if [ "${IMPORTED:-0}" != "$EXPECTED" ]; then
  echo "ERROR: Photos library count mismatch: got $IMPORTED expected $EXPECTED" >&2
  "$SCRIPT_DIR/dump_photos_manifest.sh" "$UDID" | tail -5 >&2
  exit 1
fi
echo "simulator_udid=$UDID"
