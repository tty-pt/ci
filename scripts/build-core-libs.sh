#!/bin/sh
# Build core tty-pt C libraries present under $APP_DIR/external/ as static
# archives (.a) + headers into a target SYSROOT for Linux, Android, or iOS.
#
# Environment variables:
#   APP_DIR      - path to app repo (also accepts legacy SITE_DIR)
#   SYSROOT      - destination prefix (required; must already contain third-party deps
#                  libxxhash, libjson-c, libssl, libcrypto if cross-compiling)
#   CORE_LIBS    - optional space/newline-separated list of external/* libs in DAG order
#                  (default: standard tty-pt stack; missing directories are skipped)
#   PLATFORM     - Linux | Android | iOS (default: Linux)
#   CROSS_ARCH   - target arch, e.g. arm64, x86_64 (optional)
#   CC           - C compiler (default: cc)
#   AR           - archiver (default: ar)
#   EXTRA_CFLAGS - additional target compiler flags
set -eu

APP_DIR="${APP_DIR:-${SITE_DIR:-$PWD}}"
SYSROOT="${SYSROOT:?SYSROOT must be set}"
PLATFORM="${PLATFORM:-Linux}"
CROSS_ARCH="${CROSS_ARCH:-}"
CC="${CC:-cc}"
AR="${AR:-ar}"
EXTRA_CFLAGS="${EXTRA_CFLAGS:-}"

mkdir -p "$SYSROOT/include" "$SYSROOT/lib"

DEFAULT_CORE_LIBS="
libstele
libcorm
libxylem
axil
liblemma
libhyle
libhyle-source
libbud
libhyle-bud
libpitch
axil-hyle
"
CORE_LIBS="${CORE_LIBS:-$DEFAULT_CORE_LIBS}"

CROSS_ARG=""
if [ "$PLATFORM" != "Linux" ] || [ -n "$CROSS_ARCH" ]; then
	CROSS_ARG="cross=$PLATFORM"
fi

MK_INC_ARG=""
if [ -f "$APP_DIR/external/libstele/mk/ttypt/include.mk" ]; then
	MK_INC_ARG="-I$APP_DIR/external/libstele/mk"
elif [ -f "$SYSROOT/include/ttypt/include.mk" ]; then
	MK_INC_ARG="-I$SYSROOT/include"
fi

built=0
for lib in $CORE_LIBS; do
	dir="$APP_DIR/external/$lib"
	if [ ! -f "$dir/Makefile" ]; then
		continue
	fi
	echo "==> [core-libs] Building static $lib for $PLATFORM ($CROSS_ARCH) -> $SYSROOT"
	rm -f "$dir"/src/*.o "$dir"/src/*.o.d "$dir"/lib/*.a "$dir"/objects-set.mk
	rc=0
	make $MK_INC_ARG -C "$dir" \
		$CROSS_ARG \
		${CROSS_ARCH:+CROSS_ARCH="$CROSS_ARCH"} \
		CC="$CC" \
		AR="$AR" \
		PREFIX="$SYSROOT" \
		EXTRA_CFLAGS="-O2 -I$SYSROOT/include $EXTRA_CFLAGS" \
		install-static || rc=$?
	if [ -n "$CROSS_ARG" ]; then
		rm -f "$dir"/src/*.o "$dir"/src/*.o.d "$dir"/lib/*.a
	fi
	git -C "$dir" checkout -- objects-set.mk 2>/dev/null || true
	if [ "$rc" -ne 0 ]; then
		exit "$rc"
	fi
	built=$((built + 1))
done

if [ "$built" -eq 0 ]; then
	echo "ERROR: no core libraries built from $APP_DIR/external/" >&2
	exit 1
fi

echo "==> [core-libs] Done ($built libs). Static archives in $SYSROOT/lib:"
ls -la "$SYSROOT/lib"/lib*.a
