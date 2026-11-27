#!/bin/sh
# Cross-compile pinned deps + core C libraries + static app XY modules
# into $APP_NDK_PREFIX/<abi> for Android NDK.
set -eu

APP_DIR="${APP_DIR:-${SITE_DIR:-$PWD}}"
CI_DIR="${CI_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:?ANDROID_NDK_HOME must be set}"
ANDROID_API="${ANDROID_API:-24}"
ANDROID_ABIS="${ANDROID_ABIS:-arm64-v8a x86_64}"
APP_NDK_PREFIX="${APP_NDK_PREFIX:-${SITE_NDK_PREFIX:-$CI_DIR/build/android-sysroot}}"
MODS_LOAD="${MODS_LOAD:-$APP_DIR/mods.mobile.load}"
BOOT_MOD="${BOOT_MOD:-core}"
CORE_LIBS="${CORE_LIBS:-}"

HOST_TAG="linux-x86_64"
[ "$(uname -s)" = "Darwin" ] && HOST_TAG="darwin-x86_64"
TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG"

for abi in $(printf '%s' "$ANDROID_ABIS" | tr ',' ' '); do
	case "$abi" in
		arm64-v8a)
			cc="$TOOLCHAIN/bin/aarch64-linux-android${ANDROID_API}-clang"
			arch="arm64"
			dep_target="android-arm64-v8a"
			;;
		x86_64)
			cc="$TOOLCHAIN/bin/x86_64-linux-android${ANDROID_API}-clang"
			arch="x86_64"
			dep_target="android-x86_64"
			;;
		*)
			echo "ERROR: unsupported Android ABI: $abi" >&2
			exit 1
			;;
	esac

	sysroot="$APP_NDK_PREFIX/$abi"
	ar="$TOOLCHAIN/bin/llvm-ar"
	nm="$TOOLCHAIN/bin/llvm-nm"
	objcopy="$TOOLCHAIN/bin/llvm-objcopy"

	echo "==> [android:$abi] Step 1/3: Building pinned third-party deps..."
	TARGET="$dep_target" SYSROOT="$sysroot" ANDROID_API="$ANDROID_API" \
		sh "$CI_DIR/scripts/build-deps.sh"

	echo "==> [android:$abi] Step 2/3: Building static core C libraries..."
	APP_DIR="$APP_DIR" SYSROOT="$sysroot" PLATFORM="Android" CROSS_ARCH="$arch" \
		CORE_LIBS="$CORE_LIBS" CC="$cc" AR="$ar" \
		sh "$CI_DIR/scripts/build-core-libs.sh"

	echo "==> [android:$abi] Step 3/3: Building static app XY modules..."
	APP_DIR="$APP_DIR" CI_DIR="$CI_DIR" SYSROOT="$sysroot" PLATFORM="Android" \
		MODS_LOAD="$MODS_LOAD" BOOT_MOD="$BOOT_MOD" \
		CC="$cc" AR="$ar" NM="$nm" OBJCOPY="$objcopy" \
		sh "$CI_DIR/scripts/build-static-mods.sh"
done

echo "==> [android] Sysroot ready at $APP_NDK_PREFIX"
