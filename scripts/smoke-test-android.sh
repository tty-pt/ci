#!/bin/sh
# Boot-test a built Android APK on a running emulator/device via adb.
# Verifies: APK installs, MainActivity launches, embedded C loopback server
# starts, WebView finishes loading the local page, process stays alive, and
# captures a launch screenshot.
set -eu

APK="${1:?usage: smoke-test-android.sh <apk> <app_id> [out_dir]}"
APP_ID="${2:?usage: smoke-test-android.sh <apk> <app_id> [out_dir]}"
OUT_DIR="${3:-ci/build/android-smoke}"

mkdir -p "$OUT_DIR"

echo "==> [smoke-android] Waiting for device"
adb wait-for-device
adb logcat -c

echo "==> [smoke-android] Installing $APK"
adb install -r "$APK"

echo "==> [smoke-android] Launching $APP_ID/pt.tty.axil.MainActivity"
adb shell am start -W -n "$APP_ID/pt.tty.axil.MainActivity"

i=0
while [ "$i" -lt 30 ]; do
	logs="$(adb logcat -d -s AxilApp:I AndroidRuntime:E DEBUG:F 2>/dev/null || true)"
	if printf '%s\n' "$logs" | grep -Eq 'FATAL EXCEPTION|Fatal signal|SIGSEGV|SIGABRT|SIGBUS'; then
		echo "ERROR: Android app crashed during launch:" >&2
		printf '%s\n' "$logs" >&2
		exit 1
	fi
	if printf '%s\n' "$logs" | grep -q 'Server started on http://127\.0\.0\.1:' &&
	   printf '%s\n' "$logs" | grep -Eq 'Page ready: http://127\.0\.0\.1:.*textLen=[1-9]'; then
		sleep 2
		pid="$(adb shell pidof "$APP_ID" | tr -d '\r\n' || true)"
		if [ -z "$pid" ]; then
			echo "ERROR: $APP_ID exited right after page load:" >&2
			adb logcat -d -s AxilApp:I AndroidRuntime:E DEBUG:F >&2
			exit 1
		fi
		adb exec-out screencap -p > "$OUT_DIR/android-launch.png"
		test -s "$OUT_DIR/android-launch.png"
		echo "==> [smoke-android] PASS (pid=$pid)"
		printf '%s\n' "$logs" | grep 'AxilApp'
		exit 0
	fi
	i=$((i + 1))
	sleep 1
done

echo "ERROR: Timed out waiting for AxilApp startup + WebView page load" >&2
adb logcat -d -s AxilApp:I AndroidRuntime:E DEBUG:F >&2
echo "pidof $APP_ID: $(adb shell pidof "$APP_ID" || true)" >&2
exit 1
