#!/bin/sh
# Build pinned third-party C dependencies (xxhash, json-c, OpenSSL 3.x) as
# static archives (.a) into SYSROOT for Android or iOS cross-compilation.
#
# Usage:
#   TARGET=android-arm64-v8a|android-x86_64|ios-arm64|ios-sim-arm64|ios-sim-x86_64 \
#   SYSROOT=/path/to/sysroot \
#   sh scripts/build-deps.sh
set -eu

TARGET="${TARGET:?TARGET must be set (android-arm64-v8a|android-x86_64|ios-arm64|ios-sim-arm64|ios-sim-x86_64)}"
SYSROOT="${SYSROOT:?SYSROOT must be set}"
SRC_CACHE="${SRC_CACHE:-$(dirname "$SYSROOT")/.dep-cache}"
WORK_DIR="${WORK_DIR:-$SYSROOT/.dep-build}"
JOBS="${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
DEPS="${DEPS:-xxhash json-c openssl}"

want_dep() {
	case " $DEPS " in
		*" $1 "*) return 0 ;;
		*) return 1 ;;
	esac
}

# Pinned upstream release versions + SHA-256 digests.
XXHASH_VER="0.8.3"
XXHASH_URL="https://github.com/Cyan4973/xxHash/archive/refs/tags/v${XXHASH_VER}.tar.gz"
XXHASH_SHA256="aae608dfe8213dfd05d909a57718ef82f30722c392344583d3f39050c7f29a80"

JSONC_VER="0.18-20240915"
JSONC_URL="https://github.com/json-c/json-c/archive/refs/tags/json-c-${JSONC_VER}.tar.gz"
JSONC_SHA256="3112c1f25d39eca661fe3fc663431e130cc6e2f900c081738317fba49d29e298"

OPENSSL_VER="3.4.1"
OPENSSL_URL="https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VER}/openssl-${OPENSSL_VER}.tar.gz"
OPENSSL_SHA256="002a2d6b30b58bf4bea46c43bdd96365aaf8daa6c428782aa4feee06da197df3"

LIBPNG_VER="1.6.47"
LIBPNG_URL="https://github.com/pnggroup/libpng/archive/refs/tags/v${LIBPNG_VER}.tar.gz"
LIBPNG_SHA256="631a4c58ea6c10c81f160c4b21fa8495b715d251698ebc2552077e8450f30454"

FREETYPE_VER="2.13.3"
FREETYPE_URL="https://download.savannah.gnu.org/releases/freetype/freetype-${FREETYPE_VER}.tar.gz"
FREETYPE_SHA256="5c3a8e78f7b24c20b25b54ee575d6daa40007a5f4eea2845861c3409b3021747"

mkdir -p "$SYSROOT/include" "$SYSROOT/lib" "$SRC_CACHE" "$WORK_DIR"

fetch_verified() {
	url="$1"
	dest="$2"
	sha="$3"
	if [ ! -f "$dest" ]; then
		echo "==> [deps] Downloading $(basename "$dest")..."
		curl -fLsS --retry 3 -o "${dest}.tmp" "$url"
		mv -f "${dest}.tmp" "$dest"
	fi
	if command -v sha256sum >/dev/null 2>&1; then
		actual=$(sha256sum "$dest" | awk '{print $1}')
	else
		actual=$(shasum -a 256 "$dest" | awk '{print $1}')
	fi
	if [ "$actual" != "$sha" ]; then
		echo "ERROR: SHA-256 mismatch for $dest"
		echo "  expected: $sha"
		echo "  actual:   $actual"
		rm -f "$dest"
		exit 1
	fi
}

# Configure target toolchain parameters.
case "$TARGET" in
	android-arm64-v8a)
		ANDROID_NDK_HOME="${ANDROID_NDK_HOME:?ANDROID_NDK_HOME must be set}"
		ANDROID_API="${ANDROID_API:-24}"
		HOST_TAG="linux-x86_64"
		[ "$(uname -s)" = "Darwin" ] && HOST_TAG="darwin-x86_64"
		TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG"
		export PATH="$TOOLCHAIN/bin:$PATH"
		export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
		CC="$TOOLCHAIN/bin/aarch64-linux-android${ANDROID_API}-clang"
		AR="$TOOLCHAIN/bin/llvm-ar"
		RANLIB="$TOOLCHAIN/bin/llvm-ranlib"
		TARGET_CFLAGS="-O2 -fPIC"
		CMAKE_EXTRA="-DCMAKE_TOOLCHAIN_FILE=$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-${ANDROID_API}"
		OPENSSL_TARGET="android-arm64"
		OPENSSL_EXTRA="-D__ANDROID_API__=${ANDROID_API}"
		;;
	android-x86_64)
		ANDROID_NDK_HOME="${ANDROID_NDK_HOME:?ANDROID_NDK_HOME must be set}"
		ANDROID_API="${ANDROID_API:-24}"
		HOST_TAG="linux-x86_64"
		[ "$(uname -s)" = "Darwin" ] && HOST_TAG="darwin-x86_64"
		TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST_TAG"
		export PATH="$TOOLCHAIN/bin:$PATH"
		export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
		CC="$TOOLCHAIN/bin/x86_64-linux-android${ANDROID_API}-clang"
		AR="$TOOLCHAIN/bin/llvm-ar"
		RANLIB="$TOOLCHAIN/bin/llvm-ranlib"
		TARGET_CFLAGS="-O2 -fPIC"
		CMAKE_EXTRA="-DCMAKE_TOOLCHAIN_FILE=$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake -DANDROID_ABI=x86_64 -DANDROID_PLATFORM=android-${ANDROID_API}"
		OPENSSL_TARGET="android-x86_64"
		OPENSSL_EXTRA="-D__ANDROID_API__=${ANDROID_API}"
		;;
	ios-arm64)
		SDK=$(xcrun --sdk iphoneos --show-sdk-path)
		CC="$(xcrun --sdk iphoneos -f clang)"
		AR="$(xcrun --sdk iphoneos -f ar)"
		RANLIB="$(xcrun --sdk iphoneos -f ranlib)"
		TARGET_CFLAGS="-arch arm64 -isysroot $SDK -mios-version-min=16.0 -O2 -fPIC"
		CMAKE_EXTRA="-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0"
		OPENSSL_TARGET="ios64-xcrun"
		OPENSSL_EXTRA="-mios-version-min=16.0"
		;;
	ios-sim-arm64)
		SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
		CC="$(xcrun --sdk iphonesimulator -f clang)"
		AR="$(xcrun --sdk iphonesimulator -f ar)"
		RANLIB="$(xcrun --sdk iphonesimulator -f ranlib)"
		TARGET_CFLAGS="-arch arm64 -isysroot $SDK -mios-simulator-version-min=16.0 -O2 -fPIC"
		CMAKE_EXTRA="-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0"
		OPENSSL_TARGET="iossimulator-xcrun"
		OPENSSL_EXTRA="-mios-simulator-version-min=16.0"
		;;
	ios-sim-x86_64)
		SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
		CC="$(xcrun --sdk iphonesimulator -f clang)"
		AR="$(xcrun --sdk iphonesimulator -f ar)"
		RANLIB="$(xcrun --sdk iphonesimulator -f ranlib)"
		TARGET_CFLAGS="-arch x86_64 -isysroot $SDK -mios-simulator-version-min=16.0 -O2 -fPIC"
		CMAKE_EXTRA="-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0"
		OPENSSL_TARGET="iossimulator-xcrun"
		OPENSSL_EXTRA="-mios-simulator-version-min=16.0"
		;;
	*)
		echo "ERROR: unsupported TARGET=$TARGET"
		exit 1
		;;
esac

# 1. xxHash (static libxxhash.a + headers)
if want_dep xxhash && [ ! -f "$SYSROOT/lib/libxxhash.a" ]; then
	tarball="$SRC_CACHE/xxHash-${XXHASH_VER}.tar.gz"
	fetch_verified "$XXHASH_URL" "$tarball" "$XXHASH_SHA256"
	rm -rf "$WORK_DIR/xxHash-${XXHASH_VER}"
	tar -xzf "$tarball" -C "$WORK_DIR"
	echo "==> [deps] Building libxxhash.a for $TARGET..."
	"$CC" $TARGET_CFLAGS -c "$WORK_DIR/xxHash-${XXHASH_VER}/xxhash.c" -o "$WORK_DIR/xxhash.o"
	"$AR" rcs "$SYSROOT/lib/libxxhash.a" "$WORK_DIR/xxhash.o"
	"$RANLIB" "$SYSROOT/lib/libxxhash.a" 2>/dev/null || true
	cp -f "$WORK_DIR/xxHash-${XXHASH_VER}/xxhash.h" "$WORK_DIR/xxHash-${XXHASH_VER}/xxh3.h" "$SYSROOT/include/"
fi

# 2. json-c (static libjson-c.a + <json-c/*.h>)
if want_dep json-c && [ ! -f "$SYSROOT/lib/libjson-c.a" ]; then
	tarball="$SRC_CACHE/json-c-${JSONC_VER}.tar.gz"
	fetch_verified "$JSONC_URL" "$tarball" "$JSONC_SHA256"
	rm -rf "$WORK_DIR/json-c-json-c-${JSONC_VER}" "$WORK_DIR/json-c-build"
	tar -xzf "$tarball" -C "$WORK_DIR"
	echo "==> [deps] Building libjson-c.a for $TARGET..."
	cmake -S "$WORK_DIR/json-c-json-c-${JSONC_VER}" -B "$WORK_DIR/json-c-build" \
		$CMAKE_EXTRA \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$SYSROOT" \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON \
		-DBUILD_SHARED_LIBS=OFF \
		-DBUILD_STATIC_LIBS=ON \
		-DBUILD_APPS=OFF \
		-DBUILD_TESTING=OFF \
		-DDISABLE_WERROR=ON
	cmake --build "$WORK_DIR/json-c-build" -j"$JOBS"
	cmake --install "$WORK_DIR/json-c-build"
fi

# 3. OpenSSL 3.x (static libssl.a + libcrypto.a + <openssl/*.h>)
if want_dep openssl && { [ ! -f "$SYSROOT/lib/libssl.a" ] || [ ! -f "$SYSROOT/lib/libcrypto.a" ]; }; then
	tarball="$SRC_CACHE/openssl-${OPENSSL_VER}.tar.gz"
	fetch_verified "$OPENSSL_URL" "$tarball" "$OPENSSL_SHA256"
	rm -rf "$WORK_DIR/openssl-${OPENSSL_VER}"
	tar -xzf "$tarball" -C "$WORK_DIR"
	echo "==> [deps] Building OpenSSL ${OPENSSL_VER} (libssl.a + libcrypto.a) for $TARGET..."
	(
		cd "$WORK_DIR/openssl-${OPENSSL_VER}"
		./Configure "$OPENSSL_TARGET" \
			no-shared no-tests no-apps no-docs no-dso no-ui-console \
			--prefix="$SYSROOT" --libdir=lib \
			$OPENSSL_EXTRA
		make -j"$JOBS" build_libs
		make install_dev
	)
fi

# 4. libpng (static libpng.a + <png.h>, uses NDK/iOS SDK zlib)
if want_dep libpng && [ ! -f "$SYSROOT/lib/libpng.a" ] && [ ! -f "$SYSROOT/lib/libpng16.a" ]; then
	tarball="$SRC_CACHE/libpng-${LIBPNG_VER}.tar.gz"
	fetch_verified "$LIBPNG_URL" "$tarball" "$LIBPNG_SHA256"
	rm -rf "$WORK_DIR/libpng-${LIBPNG_VER}" "$WORK_DIR/libpng-build"
	tar -xzf "$tarball" -C "$WORK_DIR"
	echo "==> [deps] Building libpng ${LIBPNG_VER} for $TARGET..."
	cmake -S "$WORK_DIR/libpng-${LIBPNG_VER}" -B "$WORK_DIR/libpng-build" \
		$CMAKE_EXTRA \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$SYSROOT" \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON \
		-DPNG_SHARED=OFF \
		-DPNG_STATIC=ON \
		-DPNG_TESTS=OFF \
		-DPNG_TOOLS=OFF \
		-DPNG_FRAMEWORK=OFF \
		-DPNG_HARDWARE_OPTIMIZATIONS=OFF
	cmake --build "$WORK_DIR/libpng-build" -j"$JOBS"
	cmake --install "$WORK_DIR/libpng-build"
	if [ -f "$SYSROOT/lib/libpng16.a" ] && [ ! -f "$SYSROOT/lib/libpng.a" ]; then
		ln -sf libpng16.a "$SYSROOT/lib/libpng.a"
	fi
fi

# 5. FreeType 2 (static libfreetype.a + <freetype2/ft2build.h>, uses NDK/iOS SDK zlib)
if want_dep freetype && [ ! -f "$SYSROOT/lib/libfreetype.a" ]; then
	tarball="$SRC_CACHE/freetype-${FREETYPE_VER}.tar.gz"
	fetch_verified "$FREETYPE_URL" "$tarball" "$FREETYPE_SHA256"
	rm -rf "$WORK_DIR/freetype-${FREETYPE_VER}" "$WORK_DIR/freetype-build"
	tar -xzf "$tarball" -C "$WORK_DIR"
	echo "==> [deps] Building freetype ${FREETYPE_VER} for $TARGET..."
	cmake -S "$WORK_DIR/freetype-${FREETYPE_VER}" -B "$WORK_DIR/freetype-build" \
		$CMAKE_EXTRA \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$SYSROOT" \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON \
		-DBUILD_SHARED_LIBS=OFF \
		-DFT_DISABLE_ZLIB=OFF \
		-DFT_DISABLE_BZIP2=ON \
		-DFT_DISABLE_PNG=ON \
		-DFT_DISABLE_HARFBUZZ=ON \
		-DFT_DISABLE_BROTLI=ON
	cmake --build "$WORK_DIR/freetype-build" -j"$JOBS"
	cmake --install "$WORK_DIR/freetype-build"
fi

rm -rf "$WORK_DIR"
echo "==> [deps] Third-party static deps ready in $SYSROOT:"
ls -la "$SYSROOT/lib"/lib*.a 2>/dev/null || true
