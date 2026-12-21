#!/usr/bin/env bash
# Run ScreenshotTests on a simulator and copy the attached screenshots to docs/screenshots/<set>/.
# Usage: scripts/export_screenshots.sh <set-name> <simulator-udid>
set -euo pipefail
SET="${1:?set name, e.g. before or after}"
UDID="${2:?simulator UDID}"
APPEARANCE="${3:-light}"   # light | dark (sets the simulator's appearance for the run, then restores light)
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/docs/screenshots/$SET"
RESULT="$(mktemp -d)/screens.xcresult"
cd "$ROOT/ios"
xcrun simctl bootstatus "$UDID" -b >/dev/null   # appearance can only change on a booted device
xcrun simctl ui "$UDID" appearance "$APPEARANCE"
trap 'xcrun simctl ui "$UDID" appearance light' EXIT
ONLY="ScreenshotTests"
[ "$APPEARANCE" = dark ] && ONLY="ScreenshotTests/testMainTabs"
TRIPLUNE_SCREENSHOTS=1 TEST_RUNNER_TRIPLUNE_SCREENSHOTS=1 xcodebuild test -project TripLune.xcodeproj -scheme TripLune \
  -destination "id=$UDID" -derivedDataPath build/dd -only-testing:"TripLuneUITests/$ONLY" \
  -resultBundlePath "$RESULT" -quiet || true
rm -rf "$OUT" && mkdir -p "$OUT"
TMP="$(mktemp -d)"
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$TMP" >/dev/null
python3 - "$TMP" "$OUT" <<'PY'
import json, shutil, sys
from pathlib import Path
src, out = Path(sys.argv[1]), Path(sys.argv[2])
manifest = json.loads((src / "manifest.json").read_text())
for test in manifest:
    for a in test.get("attachments", []):
        name = a.get("suggestedHumanReadableName") or a["exportedFileName"]
        if not name[:2].isdigit():
            continue  # XCTest's automatic snapshots; keep only the named screenshots
        stem = name.split("_")[0]
        shutil.copy(src / a["exportedFileName"], out / f"{stem.rsplit('.', 1)[0]}.png")
print("\n".join(sorted(p.name for p in out.iterdir())))
PY
