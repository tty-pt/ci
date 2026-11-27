#!/bin/sh
# Stage offline-first mobile assets (htdocs, optional seed tree, mods.load, serve.allow)
# from any Axil/Xylem app repo into OUT_ASSETS.
set -eu

APP_DIR="${APP_DIR:-${SITE_DIR:-$PWD}}"
CI_DIR="${CI_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
OUT_ASSETS="${OUT_ASSETS:-$CI_DIR/build/assets}"
MODS_LOAD="${MODS_LOAD:-$APP_DIR/mods.mobile.load}"
if [ ! -f "$MODS_LOAD" ] && [ -f "$APP_DIR/mods.load" ]; then
	MODS_LOAD="$APP_DIR/mods.load"
fi
SEED_DIR="${SEED_DIR:-}"
APP_ICON="${APP_ICON:-}"
APP_CAPABILITIES="${APP_CAPABILITIES:-}"
OUT_ANDROID_RES="${OUT_ANDROID_RES:-$CI_DIR/build/android-res}"

rm -rf "$OUT_ASSETS"
mkdir -p "$OUT_ASSETS/htdocs" "$OUT_ASSETS/seed"

if [ -d "$APP_DIR/htdocs" ]; then
	cp -f "$APP_DIR"/htdocs/*.wasm "$APP_DIR"/htdocs/*.js "$APP_DIR"/htdocs/*.css \
	      "$APP_DIR"/htdocs/*.svg "$APP_DIR"/htdocs/*.png "$APP_DIR"/htdocs/*.ico \
	      "$OUT_ASSETS/htdocs/" 2>/dev/null || true
	if [ -d "$APP_DIR/htdocs/vendor" ]; then
		cp -a "$APP_DIR/htdocs/vendor" "$OUT_ASSETS/htdocs/"
	fi
	if [ -d "$APP_DIR/htdocs/models" ]; then
		cp -a "$APP_DIR/htdocs/models" "$OUT_ASSETS/htdocs/"
	fi
fi

if [ -n "$SEED_DIR" ]; then
	for rel in $(printf '%s' "$SEED_DIR" | tr ',' ' '); do
		src="$rel"
		case "$rel" in
			/*) ;;
			*) src="$APP_DIR/$rel" ;;
		esac
		if [ -d "$src" ]; then
			cp -a "$src" "$OUT_ASSETS/seed/"
		fi
	done
fi

if [ -f "$APP_DIR/serve.allow" ]; then
	cp -f "$APP_DIR/serve.allow" "$OUT_ASSETS/serve.allow"
else
	cat > "$OUT_ASSETS/serve.allow" <<'ALLOW'
htdocs /*.css
htdocs /*.js
htdocs /*.wasm
htdocs /*.txt
htdocs /*.png
htdocs /*.svg
htdocs /*.ico
htdocs /models/*
htdocs /vendor/*
ALLOW
fi

if [ -f "$MODS_LOAD" ]; then
	cp -f "$MODS_LOAD" "$OUT_ASSETS/mods.load"
else
	: > "$OUT_ASSETS/mods.load"
fi

# Generate Android mipmaps & iOS Assets.xcassets (empty catalog if APP_ICON is unset)
APP_DIR="$APP_DIR" CI_DIR="$CI_DIR" APP_ICON="$APP_ICON" \
OUT_ANDROID_RES="$OUT_ANDROID_RES" OUT_IOS_XCASSETS="$OUT_ASSETS/Assets.xcassets" \
	sh "$CI_DIR/scripts/stage-mobile-icons.sh"

# Stage iOS Info.plist with opt-in capability usage descriptions
if [ -f "$CI_DIR/mobile/ios/Info.plist" ]; then
	has_audio=0
	has_camera=0
	for cap in $(printf '%s' "$APP_CAPABILITIES" | tr ',;' '  ' | tr '[:upper:]' '[:lower:]'); do
		case "$cap" in
			audio|mic|microphone) has_audio=1 ;;
			camera|video)         has_camera=1 ;;
		esac
	done

	extra_plist=""
	if [ "$has_audio" -eq 1 ]; then
		extra_plist="${extra_plist}	<key>NSMicrophoneUsageDescription</key>
	<string>Microphone access is used for voice and audio features.</string>
"
	fi
	if [ "$has_camera" -eq 1 ]; then
		extra_plist="${extra_plist}	<key>NSCameraUsageDescription</key>
	<string>Camera access is used for video and media capture features.</string>
"
	fi

	if [ -n "$extra_plist" ]; then
		awk -v extra="$extra_plist" '
			/^<\/dict>/ && !done { printf "%s", extra; done=1 }
			{ print }
		' "$CI_DIR/mobile/ios/Info.plist" > "$OUT_ASSETS/Info.plist"
	else
		cp -f "$CI_DIR/mobile/ios/Info.plist" "$OUT_ASSETS/Info.plist"
	fi
fi

echo "==> [assets] Staged mobile assets in $OUT_ASSETS"
