#!/bin/sh
# Read-only dump of a simulator's Photos library metadata (never touches the host Photos library).
# Usage: dump_photos_manifest.sh <simulator-udid>
set -eu
UDID="${1:?usage: dump_photos_manifest.sh <simulator-udid>}"
DB="$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Media/PhotoData/Photos.sqlite"
if [ ! -f "$DB" ]; then
  echo "Photos.sqlite not found for $UDID at $DB"
  echo "total_assets=0"
  exit 0
fi
sqlite3 -readonly "$DB" "SELECT ZFILENAME || '|' || ZWIDTH || '|' || ZHEIGHT || '|' || datetime(ZDATECREATED + 978307200, 'unixepoch') FROM ZASSET ORDER BY ZDATECREATED, ZFILENAME;"
TOTAL=$(sqlite3 -readonly "$DB" "SELECT COUNT(*) FROM ZASSET;")
echo "total_assets=$TOTAL"
