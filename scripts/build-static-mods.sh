#!/bin/sh
# Compile an app's XY modules (declared in MODS_LOAD) into per-module localized
# relocatable objects + a single static archive ($SYSROOT/lib/libapp_mods.a) +
# generated registration unit ($OUT_REG_C), using libxylem's XY_STATIC_MOD.
#
# App-agnostic: discovers each module's SRC and EXTRA_CFLAGS via
# `make -s -C mods/<mod> print-static-spec` (falling back to <mod>.c).
#
# Supported comment directives in MODS_LOAD (ignored by runtime mods.load parser):
#   # @static-deps: modA modB extmod=external/foo/src/extmod.c
#   # @keep-weak: modName:extra_sym1,extra_sym2 ...
set -eu

APP_DIR="${APP_DIR:-${SITE_DIR:-$PWD}}"
CI_DIR="${CI_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
SYSROOT="${SYSROOT:?SYSROOT must be set}"
OUT_DIR="${OUT_DIR:-$SYSROOT/obj-mods}"
OUT_REG_C="${OUT_REG_C:-$SYSROOT/xy_static_mods.c}"
MODS_LOAD="${MODS_LOAD:-$APP_DIR/mods.mobile.load}"
if [ ! -f "$MODS_LOAD" ] && [ -f "$APP_DIR/mods.load" ]; then
	MODS_LOAD="$APP_DIR/mods.load"
fi
BOOT_MOD="${BOOT_MOD:-core}"
PLATFORM="${PLATFORM:-Linux}"
CC="${CC:-cc}"
AR="${AR:-ar}"
LD="${LD:-ld}"
NM="${NM:-nm}"
OBJCOPY="${OBJCOPY:-objcopy}"
CX="${CX:-$APP_DIR/external/libbud/bin/cx}"
EXTRA_CFLAGS="${EXTRA_CFLAGS:-}"

if [ ! -f "$MODS_LOAD" ]; then
	echo "ERROR: MODS_LOAD file not found: $MODS_LOAD" >&2
	exit 1
fi

mkdir -p "$OUT_DIR" "$SYSROOT/lib"

# Parse @static-deps, @keep-weak, and runtime modules from MODS_LOAD.
ALL_MODS=""
EXT_SPECS=""
KEEP_WEAK_SPECS=""

add_mod_unique() {
	m="$1"
	case " $ALL_MODS " in
		*" $m "*) ;;
		*) ALL_MODS="$ALL_MODS $m" ;;
	esac
}

while IFS= read -r line; do
	case "$line" in
		\#\ @static-deps:*)
			rest="${line#\# @static-deps:}"
			for tok in $rest; do
				case "$tok" in
					*=*)
						m="${tok%%=*}"
						add_mod_unique "$m"
						EXT_SPECS="$EXT_SPECS $tok"
						;;
					*)
						add_mod_unique "$tok"
						;;
				esac
			done
			;;
		\#\ @keep-weak:*)
			rest="${line#\# @keep-weak:}"
			KEEP_WEAK_SPECS="$KEEP_WEAK_SPECS $rest"
			;;
		""|\#*)
			continue
			;;
		*)
			m=$(printf '%s' "$line" | awk '{print $1}')
			[ -n "$m" ] && add_mod_unique "$m"
			;;
	esac
done < "$MODS_LOAD"

if [ -z "$ALL_MODS" ]; then
	echo "ERROR: no modules found in $MODS_LOAD" >&2
	exit 1
fi

ext_src_for() {
	want="$1"
	for tok in $EXT_SPECS; do
		if [ "${tok%%=*}" = "$want" ]; then
			printf '%s' "${tok#*=}"
			return 0
		fi
	done
	return 1
}

keep_weak_syms_for() {
	want="$1"
	for tok in $KEEP_WEAK_SPECS; do
		if [ "${tok%%:*}" = "$want" ]; then
			printf '%s' "${tok#*:}" | tr ',' ' '
			return 0
		fi
	done
	return 1
}

ensure_cx() {
	if [ -x "$CX" ] && "$CX" --help >/dev/null 2>&1; then
		return 0
	fi
	CX="$OUT_DIR/cx-host"
	if [ ! -x "$CX" ]; then
		"${HOST_CC:-cc}" -O2 -I"$APP_DIR/external/libbud/include" \
			"$APP_DIR/external/libbud/src/cx.c" \
			"$APP_DIR/external/libbud/src/cx_transpile.c" \
			-o "$CX"
	fi
}

transpile_cx() {
	ensure_cx
	src_cx="$1"
	out_c="$2"
	out_h="${out_c%.c}.h"
	"$CX" --emit-header "$out_h" "$src_cx"
	"$CX" "$src_cx" -o "$out_c"
}

# Pre-transpile any .cx templates under mods/<mod>/ux/*.cx into out-of-tree $GEN_CX_DIR
# so clean CI checkouts need zero pre-generated .cx.{c,h} inside $APP_DIR.
GEN_CX_DIR="$OUT_DIR/gen-cx"
GEN_CX_INCS=""
for mod in $ALL_MODS; do
	ux_dir="$APP_DIR/mods/$mod/ux"
	[ -d "$ux_dir" ] || continue
	found_cx=0
	for cx_file in "$ux_dir"/*.cx; do
		[ -f "$cx_file" ] || continue
		if [ "$found_cx" -eq 0 ]; then
			mkdir -p "$GEN_CX_DIR/$mod/ux"
			GEN_CX_INCS="$GEN_CX_INCS -I$GEN_CX_DIR/$mod/ux"
			found_cx=1
		fi
		base=$(basename "$cx_file" .cx)
		transpile_cx "$cx_file" "$GEN_CX_DIR/$mod/ux/${base}.cx.c"
	done
done

COMMON_INCS="-I$SYSROOT/include"
[ -d "$APP_DIR/include" ] && COMMON_INCS="$COMMON_INCS -I$APP_DIR/include"
[ -d "$APP_DIR/mods/common" ] && COMMON_INCS="$COMMON_INCS -I$APP_DIR/mods/common"
[ -d "$APP_DIR/mods/common/ux" ] && COMMON_INCS="$COMMON_INCS -I$APP_DIR/mods/common/ux"
for tok in $EXT_SPECS; do
	rel="${tok#*=}"
	ext_root=$(dirname "$(dirname "$APP_DIR/$rel")")
	[ -d "$ext_root/include" ] && COMMON_INCS="$COMMON_INCS -I$ext_root/include"
done
BASE_CFLAGS="-O2 -fPIC -Wall -Wextra $COMMON_INCS $GEN_CX_INCS $EXTRA_CFLAGS"

# Rewrite relative -I flags from module Makefiles relative to $mod_src_dir.
resolve_mod_cflags() {
	base_dir="$1"
	raw_flags="$2"
	out=""
	for f in $raw_flags; do
		case "$f" in
			-I/*) out="$out $f" ;;
			-I*)  out="$out -I$base_dir/${f#-I}" ;;
			*)    out="$out $f" ;;
		esac
	done
	printf '%s' "$out"
}

localize_reloc() {
	mod="$1"
	sym="$2"
	out_obj="$3"
	shift 3
	exports_file="${out_obj}.exports"
	extra_syms=$(keep_weak_syms_for "$mod" || true)
	keep_weak=0
	if keep_weak_syms_for "$mod" >/dev/null 2>&1; then
		keep_weak=1
	fi

	if [ "$PLATFORM" = "iOS" ] || [ "$(uname -s)" = "Darwin" ]; then
		printf '_xy_mem_%s\n' "$sym" > "$exports_file"
		if [ "$keep_weak" -eq 1 ]; then
			"$NM" -m "$@" | awk '/weak external/ {print $NF}' | grep -v '^_xy_static_install_$' >> "$exports_file" || true
			for es in $extra_syms; do
				printf '_%s\n' "$es" >> "$exports_file"
			done
		fi
		sort -u -o "$exports_file" "$exports_file"
		"$LD" -r -exported_symbols_list "$exports_file" -o "$out_obj" "$@"
	else
		"$CC" -r -nostdlib -Wl,--no-gc-sections -o "$out_obj" "$@"
		printf 'xy_mem_%s\n' "$sym" > "$exports_file"
		if [ "$keep_weak" -eq 1 ]; then
			"$NM" -g -P "$out_obj" | awk '$2=="W" && $1!="xy_static_install_" {print $1}' >> "$exports_file"
			for es in $extra_syms; do
				printf '%s\n' "$es" >> "$exports_file"
			done
		fi
		"$OBJCOPY" --keep-global-symbols="$exports_file" "$out_obj"
	fi
}

RELOC_OBJS=""
MOD_LIST_FILE="$OUT_DIR/static_mods.all.load"
: > "$MOD_LIST_FILE"

for mod in $ALL_MODS; do
	sym=$(printf '%s' "$mod" | tr '.-' '__')
	echo "$mod" >> "$MOD_LIST_FILE"
	mdir="$OUT_DIR/$sym"
	mkdir -p "$mdir"

	if ext_rel=$(ext_src_for "$mod"); then
		ext_abs="$APP_DIR/$ext_rel"
		ext_root=$(dirname "$(dirname "$ext_abs")")
		ext_inc=""
		[ -d "$ext_root/include" ] && ext_inc="-I$ext_root/include"
		echo "==> [static-mods] Compiling external module $mod ($ext_rel) -> xy_mem_${sym}"
		"$CC" $BASE_CFLAGS $ext_inc \
			-DXY_STATIC_MOD="$sym" -DXY_STATIC_MOD_NAME="\"$mod\"" \
			-c "$ext_abs" \
			-o "$mdir/main.o"
		localize_reloc "$mod" "$sym" "$OUT_DIR/${sym}.reloc.o" "$mdir/main.o"
		RELOC_OBJS="$RELOC_OBJS $OUT_DIR/${sym}.reloc.o"
		continue
	fi

	mod_src_dir="$APP_DIR/mods/$mod"
	if [ ! -d "$mod_src_dir" ]; then
		echo "ERROR: module directory not found: $mod_src_dir" >&2
		exit 1
	fi

	spec_src=""
	spec_cflags=""
	if [ -f "$mod_src_dir/Makefile" ]; then
		mk_inc=""
		[ -f "$APP_DIR/external/libstele/mk/ttypt/include.mk" ] && mk_inc="-I$APP_DIR/external/libstele/mk"
		spec_out=$(make -s $mk_inc -C "$mod_src_dir" print-static-spec 2>/dev/null || true)
		spec_src=$(printf '%s\n' "$spec_out" | sed -n 's/^SRC=//p' | head -n 1)
		spec_cflags=$(printf '%s\n' "$spec_out" | sed -n 's/^CFLAGS=//p' | head -n 1)
	fi
	[ -n "$spec_src" ] || spec_src="${mod}.c"

	resolved_cflags=$(resolve_mod_cflags "$mod_src_dir" "$spec_cflags")
	mod_incs="-I$mod_src_dir"
	[ -d "$mod_src_dir/include" ] && mod_incs="$mod_incs -I$mod_src_dir/include"
	[ -d "$mod_src_dir/ux" ] && mod_incs="$mod_incs -I$mod_src_dir/ux"
	[ -d "$GEN_CX_DIR/$mod" ] && mod_incs="$mod_incs -I$GEN_CX_DIR/$mod"
	[ -d "$GEN_CX_DIR/$mod/ux" ] && mod_incs="$mod_incs -I$GEN_CX_DIR/$mod/ux"

	# Identify primary module TU (<mod>.c if present in SRC, else first source)
	primary_src=""
	extra_srcs=""
	for s in $spec_src; do
		if [ -z "$primary_src" ] && [ "$s" = "${mod}.c" ]; then
			primary_src="$s"
		else
			extra_srcs="$extra_srcs $s"
		fi
	done
	if [ -z "$primary_src" ]; then
		set -- $extra_srcs
		primary_src="$1"
		shift
		extra_srcs="$*"
	fi

	# Transpile any .cx files first so generated .cx.h headers exist for the primary TU.
	cx_inc_flags=""
	for s in $extra_srcs; do
		case "$s" in
			*.cx)
				base=$(basename "$s" .cx)
				sub=$(dirname "$s")
				mkdir -p "$mdir/$sub"
				gen_c="$mdir/$sub/${base}.cx.c"
				transpile_cx "$mod_src_dir/$s" "$gen_c"
				cx_inc_flags="-I$mdir"
				;;
		esac
	done

	echo "==> [static-mods] Compiling module $mod ($spec_src) -> xy_mem_${sym}"
	"$CC" $cx_inc_flags $mod_incs $resolved_cflags $BASE_CFLAGS \
		-DXY_STATIC_MOD="$sym" -DXY_STATIC_MOD_NAME="\"$mod\"" \
		-c "$mod_src_dir/$primary_src" \
		-o "$mdir/primary.o"
	objs="$mdir/primary.o"

	for s in $extra_srcs; do
		case "$s" in
			*.cx)
				base=$(basename "$s" .cx)
				sub=$(dirname "$s")
				gen_c="$mdir/$sub/${base}.cx.c"
				obj="$mdir/$sub/${base}.cx.o"
				"$CC" $cx_inc_flags $mod_incs $resolved_cflags $BASE_CFLAGS -DXY_STATIC_MOD_AUX -c "$gen_c" -o "$obj"
				objs="$objs $obj"
				;;
			*.c)
				base=$(basename "$s" .c)
				obj="$mdir/${base}.o"
				"$CC" $cx_inc_flags $mod_incs $resolved_cflags $BASE_CFLAGS -DXY_STATIC_MOD_AUX -c "$mod_src_dir/$s" -o "$obj"
				objs="$objs $obj"
				;;
		esac
	done

	localize_reloc "$mod" "$sym" "$OUT_DIR/${sym}.reloc.o" $objs
	RELOC_OBJS="$RELOC_OBJS $OUT_DIR/${sym}.reloc.o"
done

rm -f "$SYSROOT/lib/libapp_mods.a"
"$AR" rcs "$SYSROOT/lib/libapp_mods.a" $RELOC_OBJS

# Generate xy_static_mods.c: boot $BOOT_MOD if it's in ALL_MODS, otherwise eager-load all.
case " $ALL_MODS " in
	*" $BOOT_MOD "*)
		sh "$CI_DIR/scripts/gen-static-mods.sh" --boot "$BOOT_MOD" "$MOD_LIST_FILE" "$OUT_REG_C"
		;;
	*)
		sh "$CI_DIR/scripts/gen-static-mods.sh" "$MOD_LIST_FILE" "$OUT_REG_C"
		;;
esac

FLAGS_FILE="$SYSROOT/xy_static_mods.cflags"
: > "$FLAGS_FILE"
for mod in $ALL_MODS; do
	upper=$(printf '%s' "$mod" | tr '.-' '__' | tr '[:lower:]' '[:upper:]')
	printf '%s ' "-DXY_STATIC_${upper}" >> "$FLAGS_FILE"
done
printf '\n' >> "$FLAGS_FILE"

echo "==> [static-mods] Built $SYSROOT/lib/libapp_mods.a ($(ls -lh "$SYSROOT/lib/libapp_mods.a" | awk '{print $5}'))"
