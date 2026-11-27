#!/bin/sh
# Selectively initialize only the git submodules required for a mobile build
# (external/mk, core libraries in CORE_LIBS, and external modules in MODS_LOAD).
# Rewrites git@github.com: to https://github.com/ so public submodules work
# in CI without SSH keys, and avoids fetching unrelated/private submodules.
set -eu

APP_DIR="${APP_DIR:-$PWD}"
MODS_LOAD="${MODS_LOAD:-$APP_DIR/mods.mobile.load}"
if [ ! -f "$MODS_LOAD" ] && [ -f "$APP_DIR/mods.load" ]; then
	MODS_LOAD="$APP_DIR/mods.load"
fi

[ -f "$APP_DIR/.gitmodules" ] || exit 0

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

CANDIDATES="external/mk"
for lib in $CORE_LIBS; do
	CANDIDATES="$CANDIDATES external/$lib"
done

if [ -f "$MODS_LOAD" ]; then
	while IFS= read -r line; do
		case "$line" in
			\#\ @static-deps:*)
				rest="${line#\# @static-deps:}"
				for tok in $rest; do
					case "$tok" in
						*=external/*)
							rel="${tok#*=}"
							sub=$(printf '%s' "$rel" | awk -F/ '{print $1 "/" $2}')
							CANDIDATES="$CANDIDATES $sub"
							;;
					esac
				done
				;;
		esac
	done < "$MODS_LOAD"
fi

REGISTERED=$(git -C "$APP_DIR" config --file .gitmodules --get-regexp '^submodule\..*\.path$' | awk '{print $2}')

TO_INIT=""
for cand in $CANDIDATES; do
	if printf '%s\n' "$REGISTERED" | grep -Fxq "$cand"; then
		case " $TO_INIT " in
			*" $cand "*) ;;
			*) TO_INIT="$TO_INIT $cand" ;;
		esac
	fi
done

if [ -z "$TO_INIT" ]; then
	echo "==> [submodules] No matching mobile submodules to initialize"
	exit 0
fi

git config --global url."https://github.com/".insteadOf "git@github.com:"
echo "==> [submodules] Initializing:$TO_INIT"
git -C "$APP_DIR" submodule update --init --depth 1 $TO_INIT
