#!/bin/sh
# Build the complete iOS static AppCore.xcframework (device arm64 + simulator arm64)
# containing axil_embed + static app modules + core C libs + static xxhash, json-c, OpenSSL.
#
# Requires macOS with Xcode command-line tools (xcrun, xcodebuild, libtool).
set -eu

if [ "$(uname -s)" != "Darwin" ]; then
	echo "ERROR: build-ios-xcframework.sh must run on macOS with Xcode." >&2
	exit 1
fi

APP_DIR="${APP_DIR:-${SITE_DIR:-$PWD}}"
CI_DIR="${CI_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
BUILD_ROOT="${BUILD_ROOT:-$CI_DIR/build/ios}"
MODS_LOAD="${MODS_LOAD:-$APP_DIR/mods.mobile.load}"
BOOT_MOD="${BOOT_MOD:-core}"
CORE_LIBS="${CORE_LIBS:-}"

build_slice() {
	slice="$1"       # device | sim
	target="$2"      # ios-arm64 | ios-sim-arm64
	sdk_name="$3"    # iphoneos | iphonesimulator
	min_flag="$4"    # -mios-version-min=16.0 | -mios-simulator-version-min=16.0

	sysroot="$BUILD_ROOT/sysroot-$slice"
	sdk_path="$(xcrun --sdk "$sdk_name" --show-sdk-path)"
	cc="$(xcrun --sdk "$sdk_name" -f clang)"
	ar="$(xcrun --sdk "$sdk_name" -f ar)"
	ld="$(xcrun --sdk "$sdk_name" -f ld)"
	nm="$(xcrun --sdk "$sdk_name" -f nm)"
	target_cflags="-arch arm64 -isysroot $sdk_path $min_flag"

	echo "==> [ios:$slice] Step 1/4: Building pinned third-party deps..."
	TARGET="$target" SYSROOT="$sysroot" sh "$CI_DIR/scripts/build-deps.sh"

	echo "==> [ios:$slice] Step 2/4: Building static core C libraries..."
	APP_DIR="$APP_DIR" SYSROOT="$sysroot" PLATFORM="iOS" CROSS_ARCH="arm64" \
		CORE_LIBS="$CORE_LIBS" CC="$cc" AR="$ar" EXTRA_CFLAGS="$target_cflags" \
		sh "$CI_DIR/scripts/build-core-libs.sh"

	echo "==> [ios:$slice] Step 3/4: Building static app XY modules..."
	APP_DIR="$APP_DIR" CI_DIR="$CI_DIR" SYSROOT="$sysroot" PLATFORM="iOS" \
		MODS_LOAD="$MODS_LOAD" BOOT_MOD="$BOOT_MOD" \
		CC="$cc" AR="$ar" LD="$ld" NM="$nm" EXTRA_CFLAGS="$target_cflags" \
		sh "$CI_DIR/scripts/build-static-mods.sh"

	echo "==> [ios:$slice] Step 4/4: Merging fat static libappcore.a..."
	mkdir -p "$BUILD_ROOT/$slice"
	static_flags="$(cat "$sysroot/xy_static_mods.cflags")"
	"$cc" $target_cflags -O2 -Wall -Wextra -Werror \
		-DAXIL_EMBED_LINK_AXIL=1 \
		-I"$CI_DIR/embed" -I"$sysroot/include" \
		-c "$CI_DIR/embed/axil_embed.c" -o "$BUILD_ROOT/$slice/axil_embed.o"
	"$cc" $target_cflags -O2 -Wall -Wextra -Werror $static_flags \
		-I"$sysroot/include" \
		-c "$sysroot/xy_static_mods.c" -o "$BUILD_ROOT/$slice/xy_static_mods.o"

	static_libs=""
	for a in "$sysroot"/lib/lib*.a; do
		if [ -f "$a" ] && [ ! -L "$a" ]; then
			static_libs="$static_libs $a"
		fi
	done
	libtool -static -o "$BUILD_ROOT/$slice/libappcore.a" \
		"$BUILD_ROOT/$slice/axil_embed.o" \
		"$BUILD_ROOT/$slice/xy_static_mods.o" \
		$static_libs
}

build_slice device ios-arm64 iphoneos -mios-version-min=16.0
build_slice sim ios-sim-arm64 iphonesimulator -mios-simulator-version-min=16.0

rm -rf "$BUILD_ROOT/AppCore.xcframework"
xcodebuild -create-xcframework \
	-library "$BUILD_ROOT/device/libappcore.a" -headers "$CI_DIR/embed" \
	-library "$BUILD_ROOT/sim/libappcore.a" -headers "$CI_DIR/embed" \
	-output "$BUILD_ROOT/AppCore.xcframework"

echo "==> [ios] Built $BUILD_ROOT/AppCore.xcframework"
