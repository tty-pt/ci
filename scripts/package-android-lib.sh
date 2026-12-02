#!/bin/sh
# Cross-compile and package a pure-C tty-pt library for Android NDK ABIs
# (default: arm64-v8a and x86_64) as relocatable static sysroot tarballs:
#   <OUT_DIR>/<NAME>-<VERSION>-android-<abi>.tar.gz
#
# Tarball layout (extractable directly with `tar -xzf ... -C "$SYSROOT"`):
#   include/...
#   lib/lib*.a
#   lib/pkgconfig/*.pc   (prefix=${pcfiledir}/../..)
#   share/ttypt/mk/...   (only when the repo provides an install-mk target)
#
# Required env:
#   NAME       - package name (e.g. libstele, libcorm, libbud)
#   VERSION    - version string without leading 'v' (e.g. 1.8.0)
#   OUT_DIR    - output directory for tarballs (e.g. ${iden})
# Optional env:
#   HOST            - tty.pt package server hostname (required if tty-pt deps exist)
#   DEPS_RAW        - comma/space-separated dependency list (deps_android || deps || deps_deb)
#   ANDROID_ABIS    - space-separated ABIs (default: "arm64-v8a x86_64")
#   ANDROID_API     - Android API level (default: 24)
#   ANDROID_NDK_HOME / ANDROID_NDK_LATEST_HOME / ANDROID_NDK_ROOT
set -eu

NAME="${NAME:?NAME must be set}"
VERSION="${VERSION:?VERSION must be set}"
OUT_DIR="${OUT_DIR:?OUT_DIR must be set}"
HOST="${HOST:-}"
DEPS_RAW="${DEPS_RAW:-}"
ANDROID_ABIS="${ANDROID_ABIS:-arm64-v8a x86_64}"
ANDROID_API="${ANDROID_API:-24}"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

# Locate Android NDK on GitHub ubuntu-latest or local machines.
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_ROOT:-}}}"
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
	for base in /usr/local/lib/android/sdk/ndk "$HOME/Android/Sdk/ndk" /opt/android-ndk; do
		if [ -d "$base" ]; then
			latest="$(ls -1d "$base"/* 2>/dev/null | sort -V | tail -n 1 || true)"
			if [ -n "$latest" ] && [ -d "$latest/toolchains/llvm/prebuilt" ]; then
				NDK="$latest"
				break
			elif [ -d "$base/toolchains/llvm/prebuilt" ]; then
				NDK="$base"
				break
			fi
		fi
	done
fi
if [ -z "$NDK" ] || [ ! -d "$NDK/toolchains/llvm/prebuilt" ]; then
	echo "ERROR: Android NDK not found (checked ANDROID_NDK_HOME, ANDROID_NDK_LATEST_HOME, ANDROID_NDK_ROOT, standard paths)" >&2
	exit 1
fi
export ANDROID_NDK_HOME="$NDK"

HOST_TAG="linux-x86_64"
[ "$(uname -s)" = "Darwin" ] && HOST_TAG="darwin-x86_64"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG"
if [ ! -d "$TOOLCHAIN/bin" ]; then
	echo "ERROR: NDK LLVM toolchain directory missing: $TOOLCHAIN/bin" >&2
	exit 1
fi

# Classify dependencies into third-party static builds vs first-party tty-pt sysroot tarballs.
third_party_deps=""
tty_deps=""
add_unique() {
	list="$1"
	item="$2"
	case " $list " in
		*" $item "*) printf '%s' "$list" ;;
		*) printf '%s' "${list:+$list }$item" ;;
	esac
}

for raw in $(printf '%s' "$DEPS_RAW" | tr ',' ' '); do
	dep="$(printf '%s' "$raw" | tr -d '"' | tr -d "'")"
	[ -n "$dep" ] || continue
	[ "$dep" = "$NAME" ] && continue
	case "$dep" in
		xxhash|libxxhash-dev|xxhash-dev|xxhash-devel)
			third_party_deps="$(add_unique "$third_party_deps" xxhash)"
			;;
		json-c|libjson-c-dev|json-c-dev|json-c-devel)
			third_party_deps="$(add_unique "$third_party_deps" json-c)"
			;;
		openssl|libssl-dev|openssl-dev|openssl-devel)
			third_party_deps="$(add_unique "$third_party_deps" openssl)"
			;;
		libpng|libpng-dev|png|libpng-devel)
			third_party_deps="$(add_unique "$third_party_deps" libpng)"
			;;
		freetype|freetype2|libfreetype-dev|freetype-dev|freetype-devel)
			third_party_deps="$(add_unique "$third_party_deps" freetype)"
			;;
		zlib|zlib1g-dev|zlib-dev|zlib-devel|libbsd-dev|bsd|poppler|poppler-utils|doxygen|cmake|pkg-config|make|gcc|g++|gcc-c++|clang|git|wget|xz|libgomp1|libgomp|openmp-dev|libomp|linux-headers|libx11-dev|libX11-devel|libx11|libglfw3-dev|glfw-dev|glfw|glfw-devel|libglew-dev|glew-dev|glew|glew-devel|libcurl4-openssl-dev|curl-dev|libcurl-devel|curl|libvulkan-dev|vulkan-headers|vulkan-loader|vulkan-loader-dev|vulkan-icd-loader|vulkan-tools|glslang|glslang-tools|shaderc)
			# Built into Android NDK sysroot (zlib/bionic) or host-only build tools.
			;;
		*)
			tty_deps="$(add_unique "$tty_deps" "$dep")"
			;;
	esac
done

echo "==> [android-lib] $NAME $VERSION (NDK=$NDK, API=$ANDROID_API)"
echo "==> [android-lib] ABIs: $ANDROID_ABIS"
echo "==> [android-lib] third-party deps: ${third_party_deps:-<none>}"
echo "==> [android-lib] tty-pt deps:      ${tty_deps:-<none>}"

WORK_ROOT="$PWD/.android-lib-work"
DEP_CACHE="$WORK_ROOT/.dep-cache"
mkdir -p "$OUT_DIR" "$DEP_CACHE"

fetch_tty_dep() {
	dep="$1"
	abi="$2"
	dest="$3"
	if [ -z "$HOST" ]; then
		echo "ERROR: HOST must be set to fetch tty-pt Android dep '$dep'" >&2
		exit 1
	fi
	fname="${dep}-latest-android-${abi}.tar.gz"
	tmp="$WORK_ROOT/${fname}"
	echo "==> [android-lib] Fetching $fname from $HOST..."
	if ! curl -fsSL --retry 3 "https://${HOST}/android/${abi}/${fname}" -o "$tmp" 2>/dev/null; then
		curl -fsSL --retry 3 "http://${HOST}/android/${abi}/${fname}" -o "$tmp"
	fi
	tar -xzf "$tmp" -C "$dest"
	rm -f "$tmp"
}

for abi in $ANDROID_ABIS; do
	case "$abi" in
		arm64-v8a)
			CROSS_ARCH="arm64"
			CC="$TOOLCHAIN/bin/aarch64-linux-android${ANDROID_API}-clang"
			CXX="$TOOLCHAIN/bin/aarch64-linux-android${ANDROID_API}-clang++"
			DEPS_TARGET="android-arm64-v8a"
			;;
		x86_64)
			CROSS_ARCH="x86_64"
			CC="$TOOLCHAIN/bin/x86_64-linux-android${ANDROID_API}-clang"
			CXX="$TOOLCHAIN/bin/x86_64-linux-android${ANDROID_API}-clang++"
			DEPS_TARGET="android-x86_64"
			;;
		*)
			echo "ERROR: unsupported Android ABI '$abi'" >&2
			exit 1
			;;
	esac
	AR="$TOOLCHAIN/bin/llvm-ar"
	RANLIB="$TOOLCHAIN/bin/llvm-ranlib"

	if [ ! -x "$CC" ]; then
		echo "ERROR: Android compiler not executable: $CC" >&2
		exit 1
	fi

	SYSROOT="$WORK_ROOT/sysroot-$abi"
	STAGE="$WORK_ROOT/stage-$abi"
	rm -rf "$SYSROOT" "$STAGE"
	mkdir -p "$SYSROOT/include" "$SYSROOT/lib/pkgconfig" "$STAGE/include" "$STAGE/lib/pkgconfig"

	if [ -n "$third_party_deps" ]; then
		TARGET="$DEPS_TARGET" \
		SYSROOT="$SYSROOT" \
		DEPS="$third_party_deps" \
		SRC_CACHE="$DEP_CACHE" \
		ANDROID_API="$ANDROID_API" \
			sh "$SCRIPT_DIR/build-deps.sh"
	fi

	for dep in $tty_deps; do
		fetch_tty_dep "$dep" "$abi" "$SYSROOT"
	done

	# Ensure libstele/mk/include.mk is discoverable even when the repo has no C dep on libstele.
	MK_OVERRIDE=""
	if [ -f "$SYSROOT/share/ttypt/mk/include.mk" ]; then
		MK_OVERRIDE="$SYSROOT/share/ttypt/mk/include.mk"
	elif [ ! -f mk/include.mk ] && [ ! -f ../libstele/mk/include.mk ]; then
		MK_TOOLS="$WORK_ROOT/mk-tools"
		if [ ! -f "$MK_TOOLS/share/ttypt/mk/include.mk" ] && [ ! -f "$MK_TOOLS/mk/include.mk" ]; then
			mkdir -p "$MK_TOOLS"
			if [ -n "$HOST" ] && curl -fsSL --retry 2 "https://${HOST}/android/${abi}/libstele-latest-android-${abi}.tar.gz" -o "$WORK_ROOT/libstele-mk.tar.gz" 2>/dev/null; then
				tar -xzf "$WORK_ROOT/libstele-mk.tar.gz" -C "$MK_TOOLS"
				rm -f "$WORK_ROOT/libstele-mk.tar.gz"
			else
				rm -rf "$MK_TOOLS"
				git clone --depth 1 --branch main https://github.com/tty-pt/libstele.git "$MK_TOOLS"
			fi
		fi
		if [ -f "$MK_TOOLS/share/ttypt/mk/include.mk" ]; then
			MK_OVERRIDE="$MK_TOOLS/share/ttypt/mk/include.mk"
		elif [ -f "$MK_TOOLS/mk/include.mk" ]; then
			MK_OVERRIDE="$MK_TOOLS/mk/include.mk"
		fi
	fi

	MK_INC_DIR=""
	if [ -f "$SYSROOT/include/ttypt/include.mk" ]; then
		MK_INC_DIR="$SYSROOT/include"
	elif [ -n "${MK_TOOLS:-}" ] && [ -f "$MK_TOOLS/include/ttypt/include.mk" ]; then
		MK_INC_DIR="$MK_TOOLS/include"
	elif [ -n "${MK_TOOLS:-}" ] && [ -f "$MK_TOOLS/mk/ttypt/include.mk" ]; then
		MK_INC_DIR="$MK_TOOLS/mk"
	elif [ -f "mk/ttypt/include.mk" ]; then
		MK_INC_DIR="$PWD/mk"
	elif [ -f "../libstele/mk/ttypt/include.mk" ]; then
		MK_INC_DIR="$(CDPATH= cd -- ../libstele/mk && pwd)"
	fi
	set --
	[ -n "$MK_INC_DIR" ] && set -- -I "$MK_INC_DIR"

	# Clean objects/archives between ABIs (including nested src/*/*.o).
	for d in src ux; do
		[ -d "$d" ] && find "$d" \( -name '*.o' -o -name '*.o.d' \) -delete
	done
	rm -f lib/*.a objects-set.mk

	echo "==> [android-lib] Building static $NAME for $abi ($CROSS_ARCH)..."
	PKG_CONFIG_PATH="$SYSROOT/lib/pkgconfig" \
	PKG_CONFIG_LIBDIR="$SYSROOT/lib/pkgconfig" \
	TTYPT_MK="${MK_OVERRIDE:-${TTYPT_MK:-}}" \
	make "$@" \
		cross=Android \
		CROSS_ARCH="$CROSS_ARCH" \
		ANDROID_ABI="$abi" \
		ANDROID_API="$ANDROID_API" \
		ANDROID_NDK_HOME="$NDK" \
		CC="$CC" \
		CXX="$CXX" \
		AR="$AR" \
		RANLIB="$RANLIB" \
		PREFIX="$STAGE" \
		DESTDIR="" \
		add-prefix="$SYSROOT" \
		EXTRA_CFLAGS="-O2 -fPIC -I$SYSROOT/include" \
		install-static

	if grep -q '^install-mk:' Makefile 2>/dev/null; then
		TTYPT_MK="${MK_OVERRIDE:-${TTYPT_MK:-}}" \
		make "$@" \
			cross=Android \
			CROSS_ARCH="$CROSS_ARCH" \
			CC="$CC" \
			AR="$AR" \
			PREFIX="$STAGE" \
			DESTDIR="" \
			install-mk
	fi

	# Stage root *.pc files and rewrite all staged .pc files to be relocatable.
	for pc in *.pc; do
		[ -f "$pc" ] || continue
		install -m 644 "$pc" "$STAGE/lib/pkgconfig/$(basename "$pc")"
	done
	for pc in "$STAGE/lib/pkgconfig"/*.pc; do
		[ -f "$pc" ] || continue
		sed 's|^prefix=.*|prefix=${pcfiledir}/../..|' "$pc" > "${pc}.tmp"
		mv -f "${pc}.tmp" "$pc"
	done

	# Verify at least one static archive or header was staged.
	has_lib=0
	has_hdr=0
	if find "$STAGE/lib" -maxdepth 1 -name '*.a' -size +0c 2>/dev/null | grep -q .; then
		has_lib=1
	fi
	if find "$STAGE/include" -type f 2>/dev/null | grep -q .; then
		has_hdr=1
	fi
	if [ "$has_lib" -eq 0 ] && [ "$has_hdr" -eq 0 ]; then
		echo "ERROR: android-lib stage for $NAME ($abi) produced neither lib/*.a nor include/* files" >&2
		exit 1
	fi

	TAR="$OUT_DIR/${NAME}-${VERSION}-android-${abi}.tar.gz"
	tar -czf "$TAR" -C "$STAGE" .
	echo "==> [android-lib] Packed $TAR:"
	ls -lh "$TAR"
	tar -tzf "$TAR" | sed 's/^/    /'

	# Clean cross-compiled objects so workspace stays clean for subsequent steps.
	for d in src ux; do
		[ -d "$d" ] && find "$d" \( -name '*.o' -o -name '*.o.d' \) -delete
	done
	rm -f lib/*.a
	git checkout -- objects-set.mk 2>/dev/null || rm -f objects-set.mk
done

rm -rf "$WORK_ROOT"
echo "==> [android-lib] All Android ABIs packaged in $OUT_DIR:"
ls -lh "$OUT_DIR"/*.tar.gz
