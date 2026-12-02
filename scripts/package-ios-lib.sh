#!/bin/sh
# Cross-compile and package a pure-C tty-pt library for iOS SDK slices
# (default: arm64 device, sim-arm64 Apple Silicon simulator, sim-x86_64 Intel simulator)
# as relocatable static sysroot tarballs plus a universal XCFramework zip:
#   <OUT_DIR>/<NAME>-<VERSION>-ios-<slice>.tar.gz
#   <OUT_DIR>/<NAME>-<VERSION>-ios-xcframework.zip  (when static lib/*.a is built)
#
# Tarball layout (extractable directly with `tar -xzf ... -C "$SYSROOT"`):
#   include/...
#   lib/lib*.a
#   lib/pkgconfig/*.pc   (prefix=${pcfiledir}/../..)
#   share/ttypt/mk/...   (only when the repo provides an install-mk target)
#
# Required env:
#   NAME       - package name (e.g. libstele, libcorm, libbud)
#   VERSION    - version string without leading 'v' (e.g. 1.8.1)
#   OUT_DIR    - output directory for artifacts (e.g. ${iden})
# Optional env:
#   HOST            - tty.pt package server hostname (required if tty-pt deps exist)
#   DEPS_RAW        - comma/space-separated dependency list (deps_ios || deps || deps_brew)
#   IOS_SLICES      - space-separated slices (default: "arm64 sim-arm64 sim-x86_64")
#   IOS_MIN_VER     - iOS deployment target (default: 16.0)
set -eu

NAME="${NAME:?NAME must be set}"
VERSION="${VERSION:?VERSION must be set}"
OUT_DIR="${OUT_DIR:?OUT_DIR must be set}"
HOST="${HOST:-}"
DEPS_RAW="${DEPS_RAW:-}"
IOS_SLICES="${IOS_SLICES:-arm64 sim-arm64 sim-x86_64}"
IOS_MIN_VER="${IOS_MIN_VER:-16.0}"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

command -v xcrun >/dev/null 2>&1 || { echo "ERROR: xcrun not found (must run on macOS with Xcode)" >&2; exit 1; }

MAKE_CMD="${MAKE_CMD:-make}"
if [ "$MAKE_CMD" = "make" ] && command -v gmake >/dev/null 2>&1; then
	MAKE_CMD="gmake"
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
		openssl|openssl@3|libssl-dev|openssl-dev|openssl-devel)
			third_party_deps="$(add_unique "$third_party_deps" openssl)"
			;;
		libpng|libpng-dev|png|libpng-devel)
			third_party_deps="$(add_unique "$third_party_deps" libpng)"
			;;
		freetype|freetype2|libfreetype-dev|freetype-dev|freetype-devel)
			third_party_deps="$(add_unique "$third_party_deps" freetype)"
			;;
		zlib|zlib1g-dev|zlib-dev|zlib-devel|libbsd-dev|bsd|poppler|poppler-utils|doxygen|cmake|pkg-config|make|gcc|g++|gcc-c++|clang|git|wget|xz|libgomp1|libgomp|openmp-dev|libomp|linux-headers|libx11-dev|libX11-devel|libx11|libglfw3-dev|glfw-dev|glfw|glfw-devel|libglew-dev|glew-dev|glew|glew-devel|libcurl4-openssl-dev|curl-dev|libcurl-devel|curl|libvulkan-dev|vulkan-headers|vulkan-loader|vulkan-loader-dev|vulkan-icd-loader|vulkan-tools|glslang|glslang-tools|shaderc)
			# Built into Apple iOS SDK (libz/libSystem) or host-only build tools.
			;;
		*)
			tty_deps="$(add_unique "$tty_deps" "$dep")"
			;;
	esac
done

echo "==> [ios-lib] $NAME $VERSION (iOS >= $IOS_MIN_VER)"
echo "==> [ios-lib] slices:           $IOS_SLICES"
echo "==> [ios-lib] third-party deps: ${third_party_deps:-<none>}"
echo "==> [ios-lib] tty-pt deps:      ${tty_deps:-<none>}"

WORK_ROOT="$PWD/.ios-lib-work"
DEP_CACHE="$WORK_ROOT/.dep-cache"
mkdir -p "$OUT_DIR" "$DEP_CACHE"
OUT_DIR_ABS="$(CDPATH= cd -- "$OUT_DIR" && pwd)"

fetch_tty_dep() {
	dep="$1"
	slice="$2"
	dest="$3"
	if [ -z "$HOST" ]; then
		echo "ERROR: HOST must be set to fetch tty-pt iOS dep '$dep'" >&2
		exit 1
	fi
	fname="${dep}-latest-ios-${slice}.tar.gz"
	tmp="$WORK_ROOT/${fname}"
	echo "==> [ios-lib] Fetching $fname from $HOST..."
	if ! curl -fsSL --retry 3 "https://${HOST}/ios/${slice}/${fname}" -o "$tmp" 2>/dev/null; then
		curl -fsSL --retry 3 "http://${HOST}/ios/${slice}/${fname}" -o "$tmp"
	fi
	tar -xzf "$tmp" -C "$dest"
	rm -f "$tmp"
}

for slice in $IOS_SLICES; do
	case "$slice" in
		arm64)
			SDK_NAME="iphoneos"
			CROSS_ARCH="arm64"
			MIN_FLAG="-mios-version-min=${IOS_MIN_VER}"
			DEPS_TARGET="ios-arm64"
			;;
		sim-arm64)
			SDK_NAME="iphonesimulator"
			CROSS_ARCH="arm64"
			MIN_FLAG="-mios-simulator-version-min=${IOS_MIN_VER}"
			DEPS_TARGET="ios-sim-arm64"
			;;
		sim-x86_64)
			SDK_NAME="iphonesimulator"
			CROSS_ARCH="x86_64"
			MIN_FLAG="-mios-simulator-version-min=${IOS_MIN_VER}"
			DEPS_TARGET="ios-sim-x86_64"
			;;
		*)
			echo "ERROR: unsupported iOS slice '$slice'" >&2
			exit 1
			;;
	esac

	SDK="$(xcrun --sdk "$SDK_NAME" --show-sdk-path)"
	CC="$(xcrun --sdk "$SDK_NAME" -f clang)"
	CXX="$(xcrun --sdk "$SDK_NAME" -f clang++)"
	AR="$(xcrun --sdk "$SDK_NAME" -f ar)"
	RANLIB="$(xcrun --sdk "$SDK_NAME" -f ranlib)"

	SYSROOT="$WORK_ROOT/sysroot-$slice"
	STAGE="$WORK_ROOT/stage-$slice"
	rm -rf "$SYSROOT" "$STAGE"
	mkdir -p "$SYSROOT/include" "$SYSROOT/lib/pkgconfig" "$STAGE/include" "$STAGE/lib/pkgconfig"

	if [ -n "$third_party_deps" ]; then
		TARGET="$DEPS_TARGET" \
		SYSROOT="$SYSROOT" \
		DEPS="$third_party_deps" \
		SRC_CACHE="$DEP_CACHE" \
			sh "$SCRIPT_DIR/build-deps.sh"
	fi

	for dep in $tty_deps; do
		fetch_tty_dep "$dep" "$slice" "$SYSROOT"
	done

	# Ensure libstele/mk/include.mk is discoverable even when the repo has no C dep on libstele.
	MK_OVERRIDE=""
	if [ -f "$SYSROOT/share/ttypt/mk/include.mk" ]; then
		MK_OVERRIDE="$SYSROOT/share/ttypt/mk/include.mk"
	elif [ ! -f mk/include.mk ] && [ ! -f ../libstele/mk/include.mk ]; then
		MK_TOOLS="$WORK_ROOT/mk-tools"
		if [ ! -f "$MK_TOOLS/share/ttypt/mk/include.mk" ] && [ ! -f "$MK_TOOLS/mk/include.mk" ]; then
			mkdir -p "$MK_TOOLS"
			if [ -n "$HOST" ] && curl -fsSL --retry 2 "https://${HOST}/ios/${slice}/libstele-latest-ios-${slice}.tar.gz" -o "$WORK_ROOT/libstele-mk.tar.gz" 2>/dev/null; then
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

	# Clean objects/archives between slices (including nested src/*/*.o).
	for d in src ux; do
		[ -d "$d" ] && find "$d" \( -name '*.o' -o -name '*.o.d' \) -delete
	done
	rm -f lib/*.a objects-set.mk

	echo "==> [ios-lib] Building static $NAME for $slice ($SDK_NAME/$CROSS_ARCH)..."
	PKG_CONFIG_PATH="$SYSROOT/lib/pkgconfig" \
	PKG_CONFIG_LIBDIR="$SYSROOT/lib/pkgconfig" \
	TTYPT_MK="${MK_OVERRIDE:-${TTYPT_MK:-}}" \
	"$MAKE_CMD" "$@" \
		cross=iOS \
		CROSS_ARCH="$CROSS_ARCH" \
		IOS_SDK="$SDK" \
		IOS_SDK_NAME="$SDK_NAME" \
		IOS_MIN_VER="$IOS_MIN_VER" \
		IOS_SLICE="$slice" \
		CC="$CC" \
		CXX="$CXX" \
		AR="$AR" \
		RANLIB="$RANLIB" \
		PREFIX="$STAGE" \
		DESTDIR="" \
		add-prefix="$SYSROOT" \
		EXTRA_CFLAGS="-arch $CROSS_ARCH -isysroot $SDK $MIN_FLAG -O2 -fPIC -I$SYSROOT/include" \
		install-static

	if grep -q '^install-mk:' Makefile 2>/dev/null; then
		TTYPT_MK="${MK_OVERRIDE:-${TTYPT_MK:-}}" \
		"$MAKE_CMD" "$@" \
			cross=iOS \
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

	has_lib=0
	has_hdr=0
	if find "$STAGE/lib" -maxdepth 1 -name '*.a' -size +0c 2>/dev/null | grep -q .; then
		has_lib=1
	fi
	if find "$STAGE/include" -type f 2>/dev/null | grep -q .; then
		has_hdr=1
	fi
	if [ "$has_lib" -eq 0 ] && [ "$has_hdr" -eq 0 ]; then
		echo "ERROR: ios-lib stage for $NAME ($slice) produced neither lib/*.a nor include/* files" >&2
		exit 1
	fi

	TAR="$OUT_DIR/${NAME}-${VERSION}-ios-${slice}.tar.gz"
	tar -czf "$TAR" -C "$STAGE" .
	echo "==> [ios-lib] Packed $TAR:"
	ls -lh "$TAR"
	tar -tzf "$TAR" | sed 's/^/    /'

	for d in src ux; do
		[ -d "$d" ] && find "$d" \( -name '*.o' -o -name '*.o.d' \) -delete
	done
	rm -f lib/*.a
	git checkout -- objects-set.mk 2>/dev/null || rm -f objects-set.mk
done

# Build universal XCFramework zip when both device (arm64) and simulator archive(s) exist.
DEV_STAGE="$WORK_ROOT/stage-arm64"
SIM_ARM_STAGE="$WORK_ROOT/stage-sim-arm64"
SIM_X64_STAGE="$WORK_ROOT/stage-sim-x86_64"
PRIMARY_LIB=""
if [ -f "$DEV_STAGE/lib/${NAME}.a" ]; then
	PRIMARY_LIB="${NAME}.a"
elif [ -f "$DEV_STAGE/lib/lib${NAME}.a" ]; then
	PRIMARY_LIB="lib${NAME}.a"
else
	first_a="$(find "$DEV_STAGE/lib" -maxdepth 1 -name '*.a' 2>/dev/null | sort | head -n 1 || true)"
	[ -n "$first_a" ] && PRIMARY_LIB="$(basename "$first_a")"
fi

if [ -n "$PRIMARY_LIB" ] && command -v xcodebuild >/dev/null 2>&1; then
	XCF_DIR="$WORK_ROOT/xcf"
	mkdir -p "$XCF_DIR"
	SIM_LIB=""
	if [ -f "$SIM_ARM_STAGE/lib/$PRIMARY_LIB" ] && [ -f "$SIM_X64_STAGE/lib/$PRIMARY_LIB" ]; then
		SIM_LIB="$XCF_DIR/$PRIMARY_LIB"
		lipo -create \
			"$SIM_ARM_STAGE/lib/$PRIMARY_LIB" \
			"$SIM_X64_STAGE/lib/$PRIMARY_LIB" \
			-output "$SIM_LIB"
	elif [ -f "$SIM_ARM_STAGE/lib/$PRIMARY_LIB" ]; then
		SIM_LIB="$SIM_ARM_STAGE/lib/$PRIMARY_LIB"
	elif [ -f "$SIM_X64_STAGE/lib/$PRIMARY_LIB" ]; then
		SIM_LIB="$SIM_X64_STAGE/lib/$PRIMARY_LIB"
	fi

	if [ -n "$SIM_LIB" ]; then
		XCF_OUT="$XCF_DIR/${NAME}.xcframework"
		rm -rf "$XCF_OUT"
		if [ -d "$DEV_STAGE/include" ] && find "$DEV_STAGE/include" -type f 2>/dev/null | grep -q .; then
			xcodebuild -create-xcframework \
				-library "$DEV_STAGE/lib/$PRIMARY_LIB" -headers "$DEV_STAGE/include" \
				-library "$SIM_LIB" -headers "$DEV_STAGE/include" \
				-output "$XCF_OUT"
		else
			xcodebuild -create-xcframework \
				-library "$DEV_STAGE/lib/$PRIMARY_LIB" \
				-library "$SIM_LIB" \
				-output "$XCF_OUT"
		fi
		XCF_ZIP="$OUT_DIR_ABS/${NAME}-${VERSION}-ios-xcframework.zip"
		(cd "$XCF_DIR" && zip -qry "$XCF_ZIP" "${NAME}.xcframework")
		echo "==> [ios-lib] Packed $XCF_ZIP:"
		ls -lh "$XCF_ZIP"
	fi
fi

rm -rf "$WORK_ROOT"
echo "==> [ios-lib] All iOS artifacts packaged in $OUT_DIR:"
ls -lh "$OUT_DIR"/*
