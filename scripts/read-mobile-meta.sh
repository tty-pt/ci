#!/bin/sh
# Parse optional `# @key: value` directives from a repo's mods.mobile.load
# and print KEY=VALUE lines (compatible with $GITHUB_ENV or POSIX shell).
# Usage: read-mobile-meta.sh <mods.mobile.load> <fallback_name>
set -eu

MODS_LOAD="${1:?usage: read-mobile-meta.sh <mods.mobile.load> <fallback_name>}"
FALLBACK_NAME="${2:-app}"

app_id=""
app_name=""
boot_mod=""
core_libs=""
seed_dir=""
assets_build=""
android_abis=""
app_icon=""
app_capabilities=""

if [ -f "$MODS_LOAD" ]; then
	while IFS= read -r line; do
		case "$line" in
			\#\ @app-id:*)       app_id=$(printf '%s' "${line#\# @app-id:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @app-name:*)     app_name=$(printf '%s' "${line#\# @app-name:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @boot-mod:*)     boot_mod=$(printf '%s' "${line#\# @boot-mod:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @core-libs:*)    core_libs=$(printf '%s' "${line#\# @core-libs:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @seed-dir:*)     seed_dir=$(printf '%s' "${line#\# @seed-dir:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @assets-build:*) assets_build=$(printf '%s' "${line#\# @assets-build:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @android-abis:*) android_abis=$(printf '%s' "${line#\# @android-abis:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @icon:*)         app_icon=$(printf '%s' "${line#\# @icon:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//') ;;
			\#\ @capabilities:*) app_capabilities=$(printf '%s' "${line#\# @capabilities:}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]') ;;
		esac
	done < "$MODS_LOAD"
fi

[ -n "$app_id" ]       || app_id="pt.tty.${FALLBACK_NAME}"
[ -n "$app_name" ]     || app_name="${FALLBACK_NAME}"
[ -n "$boot_mod" ]     || boot_mod="core"
[ -n "$android_abis" ] || android_abis="arm64-v8a x86_64"

printf 'APP_ID=%s\n' "$app_id"
printf 'APP_NAME=%s\n' "$app_name"
printf 'BOOT_MOD=%s\n' "$boot_mod"
printf 'CORE_LIBS=%s\n' "$core_libs"
printf 'SEED_DIR=%s\n' "$seed_dir"
printf 'ASSETS_BUILD=%s\n' "$assets_build"
printf 'ANDROID_ABIS=%s\n' "$android_abis"
printf 'APP_ICON=%s\n' "$app_icon"
printf 'APP_CAPABILITIES=%s\n' "$app_capabilities"
