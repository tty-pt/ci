# Local developer entrypoint for generic Axil/Xylem mobile builds.
# Usage: APP_DIR=~/site APP_ID=pt.tty.site APP_NAME=tty-pt make -C ~/ci/mobile <target>

CI_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
APP_DIR ?= $(HOME)/site
APP_ID ?= pt.tty.app
APP_NAME ?= tty-pt
APP_ARTIFACT_NAME ?= $(APP_NAME)-android
MODS_LOAD ?= $(APP_DIR)/mods.mobile.load
BOOT_MOD ?= core
SEED_DIR ?=
APP_ICON ?=
APP_CAPABILITIES ?=
ANDROID_ABIS ?= arm64-v8a
LINUX_STATIC_SYSROOT := $(CI_DIR)/build/linux-static-sysroot
ASSETS_DIR := $(CI_DIR)/build/assets
ANDROID_RES_DIR := $(CI_DIR)/build/android-res

.PHONY: stage-assets build-static-linux test-static-embed build-android-sysroot build-android build-android-docker build-ios

stage-assets:
	APP_DIR="$(APP_DIR)" CI_DIR="$(CI_DIR)" OUT_ASSETS="$(ASSETS_DIR)" \
		OUT_ANDROID_RES="$(ANDROID_RES_DIR)" \
		MODS_LOAD="$(MODS_LOAD)" SEED_DIR="$(SEED_DIR)" \
		APP_ICON="$(APP_ICON)" APP_CAPABILITIES="$(APP_CAPABILITIES)" \
		sh "$(CI_DIR)/scripts/stage-mobile-assets.sh"

build-static-linux:
	APP_DIR="$(APP_DIR)" SYSROOT="$(LINUX_STATIC_SYSROOT)" PLATFORM=Linux \
		sh "$(CI_DIR)/scripts/build-core-libs.sh"
	APP_DIR="$(APP_DIR)" CI_DIR="$(CI_DIR)" SYSROOT="$(LINUX_STATIC_SYSROOT)" PLATFORM=Linux \
		MODS_LOAD="$(MODS_LOAD)" BOOT_MOD="$(BOOT_MOD)" \
		sh "$(CI_DIR)/scripts/build-static-mods.sh"

test-static-embed: build-static-linux
	@mkdir -p "$(CI_DIR)/build"
	cc -O2 -Wall -Wextra -DAXIL_EMBED_LINK_AXIL \
		-I"$(CI_DIR)/embed" -I"$(LINUX_STATIC_SYSROOT)/include" \
		$$(cat "$(LINUX_STATIC_SYSROOT)/xy_static_mods.cflags") \
		"$(CI_DIR)/embed/test_app_static_embed.c" "$(CI_DIR)/embed/axil_embed.c" \
		"$(LINUX_STATIC_SYSROOT)/xy_static_mods.c" \
		-Wl,--start-group \
		"$(LINUX_STATIC_SYSROOT)"/lib/lib*.a \
		-Wl,--end-group \
		-ljson-c -lxxhash -lssl -lcrypto -lcrypt -lpthread -ldl -lm \
		-o "$(CI_DIR)/build/test_app_static_embed"
	SEED_DIR="$(SEED_DIR)" "$(CI_DIR)/build/test_app_static_embed" "$(APP_DIR)" "$(MODS_LOAD)" $(TEST_ROUTES)
	rm -f "$(CI_DIR)/build/test_app_static_embed"

build-android-sysroot:
	@if [ -z "$(ANDROID_NDK_HOME)" ]; then \
		echo "ERROR: ANDROID_NDK_HOME is not set. Use 'make build-android-docker' or install NDK."; \
		exit 1; \
	fi
	APP_DIR="$(APP_DIR)" CI_DIR="$(CI_DIR)" \
		APP_NDK_PREFIX="$(CI_DIR)/build/android-sysroot" \
		MODS_LOAD="$(MODS_LOAD)" BOOT_MOD="$(BOOT_MOD)" ANDROID_ABIS="$(ANDROID_ABIS)" \
		sh "$(CI_DIR)/scripts/build-android-sysroot.sh"

build-android: stage-assets build-android-sysroot
	APP_ID="$(APP_ID)" APP_NAME="$(APP_NAME)" APP_ARTIFACT_NAME="$(APP_ARTIFACT_NAME)" \
		APP_ASSETS_DIR="$(ASSETS_DIR)" APP_RES_DIR="$(ANDROID_RES_DIR)" \
		APP_CAPABILITIES="$(APP_CAPABILITIES)" \
		APP_NDK_PREFIX="$(CI_DIR)/build/android-sysroot" \
		ANDROID_ABIS="$(ANDROID_ABIS)" \
		gradle -p "$(CI_DIR)/mobile/android" assembleDebug

build-android-docker: stage-assets
	docker build -f "$(CI_DIR)/docker/android-builder/Dockerfile" -t ttypt-android-builder "$(CI_DIR)"
	docker run --rm \
		--user "$$(id -u):$$(id -g)" \
		-v "$(APP_DIR):/work/app" \
		-v "$(CI_DIR):/work/ci" \
		-e HOME=/tmp \
		-e GRADLE_USER_HOME=/work/ci/build/.gradle \
		-e ANDROID_ABIS="$(ANDROID_ABIS)" \
		-e APP_DIR=/work/app \
		-e CI_DIR=/work/ci \
		-e APP_ID="$(APP_ID)" \
		-e APP_NAME="$(APP_NAME)" \
		-e APP_ARTIFACT_NAME="$(APP_ARTIFACT_NAME)" \
		-e APP_CAPABILITIES="$(APP_CAPABILITIES)" \
		-e MODS_LOAD=/work/app/$$(basename "$(MODS_LOAD)") \
		-e BOOT_MOD="$(BOOT_MOD)" \
		-e APP_ASSETS_DIR=/work/ci/build/assets \
		-e APP_RES_DIR=/work/ci/build/android-res \
		-e APP_NDK_PREFIX=/work/ci/build/android-sysroot \
		ttypt-android-builder \
		sh -c 'set -eu; sh /work/ci/scripts/build-android-sysroot.sh && gradle -p /work/ci/mobile/android assembleDebug'

build-ios: stage-assets
	APP_DIR="$(APP_DIR)" CI_DIR="$(CI_DIR)" MODS_LOAD="$(MODS_LOAD)" BOOT_MOD="$(BOOT_MOD)" \
		sh "$(CI_DIR)/scripts/build-ios-xcframework.sh"
