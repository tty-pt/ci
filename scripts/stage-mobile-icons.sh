#!/bin/sh
# Generate Android mipmaps and iOS Assets.xcassets/AppIcon.appiconset from a single PNG.
# When APP_ICON is empty, stages an empty Assets.xcassets catalog and clean android-res dir.
# Usage: APP_DIR=<dir> APP_ICON=<rel-or-abs-png> OUT_ANDROID_RES=<dir> OUT_IOS_XCASSETS=<dir> sh stage-mobile-icons.sh
set -eu

APP_DIR="${APP_DIR:-$PWD}"
CI_DIR="${CI_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
APP_ICON="${APP_ICON:-}"
OUT_ANDROID_RES="${OUT_ANDROID_RES:-$CI_DIR/build/android-res}"
OUT_IOS_XCASSETS="${OUT_IOS_XCASSETS:-$CI_DIR/build/assets/Assets.xcassets}"

rm -rf "$OUT_ANDROID_RES" "$OUT_IOS_XCASSETS"
mkdir -p "$OUT_ANDROID_RES" "$OUT_IOS_XCASSETS"

cat > "$OUT_IOS_XCASSETS/Contents.json" <<'JSON'
{
  "info": {
    "author": "xcode",
    "version": 1
  }
}
JSON

if [ -z "$APP_ICON" ]; then
	exit 0
fi

case "$APP_ICON" in
	/*) SRC_ICON="$APP_ICON" ;;
	*)  SRC_ICON="$APP_DIR/$APP_ICON" ;;
esac

if [ ! -f "$SRC_ICON" ]; then
	echo "ERROR: APP_ICON not found: $SRC_ICON" >&2
	exit 1
fi

resize_png() {
	src="$1"
	dst="$2"
	size="$3"
	mkdir -p "$(dirname "$dst")"
	if command -v sips >/dev/null 2>&1; then
		sips -s format png -z "$size" "$size" "$src" --out "$dst" >/dev/null
	elif python3 -c "import PIL" >/dev/null 2>&1; then
		python3 - "$src" "$dst" "$size" <<'PY'
import sys
from PIL import Image
src, dst, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
img = Image.open(src).convert("RGBA")
img = img.resize((size, size), Image.Resampling.LANCZOS)
img.save(dst, format="PNG")
PY
	elif command -v magick >/dev/null 2>&1; then
		magick "$src" -resize "${size}x${size}!" "$dst"
	elif command -v convert >/dev/null 2>&1; then
		convert "$src" -resize "${size}x${size}!" "$dst"
	else
		echo "ERROR: no PNG resizer found (need sips, python3-pil, or imagemagick)" >&2
		exit 1
	fi
}

# Android launcher icons across standard densities
for pair in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
	density="${pair%%:*}"
	px="${pair##*:}"
	resize_png "$SRC_ICON" "$OUT_ANDROID_RES/mipmap-${density}/ic_launcher.png" "$px"
done

# iOS universal single-size AppIcon (Xcode 14+ / iOS 16+)
IOS_ICONSET="$OUT_IOS_XCASSETS/AppIcon.appiconset"
resize_png "$SRC_ICON" "$IOS_ICONSET/icon-1024.png" 1024
cat > "$IOS_ICONSET/Contents.json" <<'JSON'
{
  "images": [
    {
      "filename": "icon-1024.png",
      "idiom": "universal",
      "platform": "ios",
      "size": "1024x1024"
    }
  ],
  "info": {
    "author": "xcode",
    "version": 1
  }
}
JSON

echo "==> [icons] Generated Android mipmaps and iOS AppIcon from $SRC_ICON"
