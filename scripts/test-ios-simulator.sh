#!/usr/bin/env bash
# Start an app from build-ios.sh on a simulated iPhone 11, wait for its READY line, take a picture.
# Usage: test-ios-simulator.sh <app> <bundle id> <name for the results> [folder copied into Documents]
# Results: out/ios/<name>.png, <name>.log
set -uo pipefail
APP="$1"; ID="$2"; NAME="$3"; SEED="${4:-}"
OUT="$(cd "$(dirname "$0")/.." && pwd)/out/ios"
DEV="$(xcrun simctl list devices | sed -n 's/.*acrobato-test (\([0-9A-F-]*\)).*/\1/p' | head -1)"
if [ -z "$DEV" ]; then
  RT="$(xcrun simctl list runtimes | sed -n 's/^iOS 26.*- \(com\.apple.*\)$/\1/p' | tail -1)"
  DEV="$(xcrun simctl create acrobato-test com.apple.CoreSimulator.SimDeviceType.iPhone-11 "$RT")" || exit 1
  xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" -b
fi
xcrun simctl uninstall "$DEV" "$ID" 2>/dev/null
xcrun simctl install "$DEV" "$APP" || exit 1
DOCS="$(xcrun simctl get_app_container "$DEV" "$ID" data)/Documents"
[ -n "$SEED" ] && mkdir -p "$DOCS" && cp -R "$SEED/." "$DOCS/"
# The list is read to its end first: "| grep -q" stops early, which breaks the pipe and looks like "not running"
running() { local list; list="$(xcrun simctl spawn "$DEV" launchctl list)"; [[ "$list" == *"$ID"* ]]; }
xcrun simctl launch "$DEV" "$ID" || exit 1
ok=1
for _ in $(seq 60); do
  grep -q READY "$DOCS/acrobato.log" 2>/dev/null && { ok=0; break; }
  running || { echo "the app closed itself"; break; }
  sleep 1
done
sleep 5
xcrun simctl io "$DEV" screenshot "$OUT/$NAME.png"
running || { echo "$NAME: not running any more"; ok=1; }
{ cat "$DOCS/acrobato.log"; echo "---- es_log"; tail -n 60 "$DOCS/system/configs/emulationstation/es_log.txt"
  echo "---- files"; find "$DOCS" -maxdepth 2 | head -40
  if [ $ok != 0 ]; then
    echo "---- crash report"
    for _ in $(seq 30); do R="$(ls -t ~/Library/Logs/DiagnosticReports/"$(basename "$APP" .app)"*.ips 2>/dev/null | head -1)"; [ -n "$R" ] && break; sleep 2; done
    [ -n "${R:-}" ] && python3 "$(dirname "$0")/read-ios-crash.py" "$R"
  fi
} > "$OUT/$NAME.log" 2>&1
xcrun simctl terminate "$DEV" "$ID" 2>/dev/null
cat "$OUT/$NAME.log"
# a small copy in the log, for reading results without downloading them
if sips -Z 900 -s format jpeg -s formatOptions 45 "$OUT/$NAME.png" --out "$OUT/$NAME.jpg" >/dev/null 2>&1; then
  echo "PICTURE-BEGIN $NAME"; base64 -b 200 -i "$OUT/$NAME.jpg"; echo "PICTURE-END"; rm "$OUT/$NAME.jpg"
fi
exit $ok
