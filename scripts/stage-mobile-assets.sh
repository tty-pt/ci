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

echo "==> [assets] Staged mobile assets in $OUT_ASSETS"
