#!/bin/sh
# Boot-test a built iOS Simulator .app bundle via xcrun simctl.
# Verifies: Simulator boots, app installs & launches, embedded C loopback server
# starts, WKWebView finishes loading the local page, process stays alive, and
# captures a launch screenshot.
set -eu

APP_BUNDLE="${1:?usage: smoke-test-ios.sh <app_bundle> <app_id> [out_dir]}"
APP_ID="${2:?usage: smoke-test-ios.sh <app_bundle> <app_id> [out_dir]}"
OUT_DIR="${3:-ci/build/ios/smoke}"

mkdir -p "$OUT_DIR"

UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
for runtime, devs in sorted(data.get("devices", {}).items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for d in devs:
        if d.get("isAvailable") and "iPhone" in d.get("name", ""):
            print(d["udid"])
            sys.exit(0)
sys.exit(1)
')"

cleanup() {
	xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> [smoke-ios] Booting iOS Simulator $UDID"
xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$UDID" -b

echo "==> [smoke-ios] Installing $APP_BUNDLE"
xcrun simctl install "$UDID" "$APP_BUNDLE"

echo "==> [smoke-ios] Launching $APP_ID"
launch_out="$(xcrun simctl launch "$UDID" "$APP_ID")"
echo "$launch_out"
app_pid="$(printf '%s\n' "$launch_out" | awk '{print $NF}')"

i=0
while [ "$i" -lt 30 ]; do
	if [ -n "$app_pid" ] && ! kill -0 "$app_pid" 2>/dev/null; then
		echo "ERROR: $APP_ID (pid=$app_pid) exited unexpectedly:" >&2
		xcrun simctl spawn "$UDID" log show \
			--predicate 'subsystem == "pt.tty.axil" OR process == "AxilApp"' \
			--last 2m --style compact >&2 || true
		exit 1
	fi

	logs="$(xcrun simctl spawn "$UDID" log show \
		--predicate 'subsystem == "pt.tty.axil"' \
		--last 2m --style compact 2>/dev/null || true)"

	if printf '%s\n' "$logs" | grep -q 'AxilApp: server started on http://127\.0\.0\.1:' &&
	   printf '%s\n' "$logs" | grep -q 'AxilApp: page loaded http://127\.0\.0\.1:'; then
		sleep 1
		if [ -n "$app_pid" ] && ! kill -0 "$app_pid" 2>/dev/null; then
			echo "ERROR: $APP_ID crashed right after page load" >&2
			exit 1
		fi
		xcrun simctl io "$UDID" screenshot "$OUT_DIR/ios-launch.png"
		test -s "$OUT_DIR/ios-launch.png"
		echo "==> [smoke-ios] PASS (pid=$app_pid)"
		printf '%s\n' "$logs" | grep 'AxilApp:'
		exit 0
	fi
	i=$((i + 1))
	sleep 1
done

echo "ERROR: Timed out waiting for AxilApp startup + WKWebView page load" >&2
xcrun simctl spawn "$UDID" log show \
	--predicate 'subsystem == "pt.tty.axil" OR process == "AxilApp"' \
	--last 2m --style compact >&2 || true
exit 1
