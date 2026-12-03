# Changelog

All notable changes to `tty-pt/ci` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- **Reusable Software Docs Publishing Workflow (`.github/workflows/docs.yml`, `.github/workflows/all-in-one.yml`, `scripts/publish-software-docs.sh`, `scripts/test-publish-software-docs.sh`)**:
  - Added reusable `docs.yml` workflow and `.ttypt-docs` publisher (`bb53a3d`) generating Doxygen `man(3)` pages and uploading project docs (`README.md`, `CHANGELOG.md`, `LICENSE`, `docs/`, `man/`) to `tty.pt:/var/www/var/software/<slug>`.
  - Added gated software documentation ACL metadata (`private`, `group`, `users`, `bark_app`), `0750` remote directory permissions for private slugs, and preservation of remote `users` ACL files (`38566b5`).
  - Added `workflow_dispatch` (`repo`, `ref`, `src`, `name`, `category`) to `.github/workflows/docs.yml` for on-demand public docs refreshes without cutting a full release tag.
- **Automatic `npm/include` & `npm/*.pc` Pre-Pack Sync (`.github/workflows/npm.yml`)**:
  - Synchronizes canonical repository `include/` and `*.pc` files into `npm/` before `npm pack` (`704dc5d`) so published `@tty-pt/*` npm tarballs can never ship drifted C headers or pkg-config metadata.

### Fixed
- **Version-Sorted Pacman, Winget & Scoop Publishing (`publish/action.yml`)**:
  - Replaced ASCII glob/sort ordering with `sort -V` / `sort -Vr` across Pacman `repo-add`, Winget `index.json`, and Scoop manifests (`596a5fb`) so double-digit minor versions (e.g. `1.10.0` vs `1.9.1`) never downgrade the live package index.
- **PID-Qualified Temp Index & Unprovisioned Docs Root Skip (`publish/action.yml`, `scripts/publish-software-docs.sh`)**:
  - PID-qualified `index.html.tmp.$$` to eliminate concurrent temp-file collisions during parallel publishes and skipped unprovisioned remote docs roots gracefully (`a1bfe27`).

## [2026-12-02] — 9/9 Cross-Platform Parity & Publish Hardening

### Added
- **SSH/SCP/rsync Publish Contention Hardening (`scripts/ssh-retry.sh`, `scripts/test-ssh-retry.sh`, `publish/action.yml`, `package/action.yml`, `scripts/publish-npm-static.sh`)**:
  - Added POSIX `ssh-retry.sh` with exponential backoff + jitter and `--stdin` replay for transient `MaxStartups` transport errors (`ssh` 255, `scp` 1/255, `rsync` 10/12/30/35/255) while failing fast on real remote command errors (`2a0b473`).
  - Wired `ConnectTimeout 15`, `ConnectionAttempts 3`, `ServerAliveInterval 15`, idempotent remote lock ownership checks, and exit-42 vs transport-drop separation for `existing.json` packument fetches.
- **Auto-Generated SwiftPM Umbrella Registry & Windows Scoop Bucket (`publish/action.yml`)**:
  - Automatically publishes `https://tty.pt/ios/xcframework/Package.swift` + per-package SwiftPM manifests on `ios-lib` publish (`5e8482b`, `0daa3a7`).
  - Automatically generates Windows Scoop manifests under `https://tty.pt/winget/scoop/` and strips CRLF from `.installer.yaml` for valid `winget/index.json` (`b74251b`, `ec017ba`, `28619ef`).
- **Mobile Static Third-Party Sysroots (`scripts/build-deps.sh`, `scripts/package-android-lib.sh`, `scripts/package-ios-lib.sh`)**:
  - Added pinned static cross-compilation for `libpng 1.6.47` and `freetype 2.13.3` plus CMake cross-compilation variables (`CXX`, `ANDROID_ABI`, `IOS_SDK`) (`dd4fce3`).

### Changed
- **OpenBSD Packaging Hardening (`package/action.yml`, `publish/action.yml`)**:
  - Replaced exact-version `@depend` pins with wildcard `@depend` specs (`42a4051`), added stale `tty-pt` package cleanup in `ci-chroot`, and switched OpenBSD `index.html` writes to atomic temp-file `mv -f` (`b08f452`).
- **Single-Job Consolidated macOS Runner & Packaging Fixes (`.github/workflows/all-in-one.yml`, `package/action.yml`, `publish/action.yml`)**:
  - Consolidated `brew arm64`, `ios-lib`, and `brew x86_64` onto one sequential `macos-15-intel` job with submodule cleaning between arches (`8d1fa3d`, `85c5ac4`, `010bcf9`).
  - Isolated Alpine `abuild` into `apkbuild/`, added RPM `${PREFIX}/etc/*` packaging for `service.mk`, and cloned upstream `tty-pt` deps with `--recurse-submodules --shallow-submodules` on `node-arm64` (`e651754`, `072aecd`, `adea661`).

## [2026-11-30] — Self-Hosted `https://tty.pt/npm/` & Mobile Static Libraries

### Added
- **Self-Hosted Static npm Registry (`scripts/publish-npm-static.sh`, `scripts/update-npm-packument.mjs`, `scripts/backfill-npm-static.sh`, `.github/workflows/npm.yml`)**:
  - Attached verified `.tgz` tarballs to GitHub Releases, published packuments to `https://tty.pt/npm/`, resolved `@tty-pt/*` deps from `https://tty.pt/npm/` during `pack`/`verify`, and demoted `registry.npmjs.org` to a non-blocking mirror (`c0ea4de`..`f8663f9`).
- **Standalone Android & iOS Static Library Targets (`scripts/package-android-lib.sh`, `scripts/package-ios-lib.sh`)**:
  - Added `format: android-lib` (`arm64-v8a`, `x86_64`) and `format: ios-lib` (`arm64`, `sim-arm64`, `sim-x86_64`, universal `.xcframework.zip`) with dynamic `publish_to` matrix filtering (`4a81fd2`, `4ccadd5`, `83976c0`).

### Changed
- **Cross-Compiled `brew arm64` & `darwin-arm64` N-API Prebuild on `macos-15-intel` (`71087e5`)** and gated legacy `tty-pt/mk` clone on `../mk/` includes (`07185db`).

## [2026-11-16 .. 2026-11-18] — 6-Platform Node-API Prebuilds & Arch/Windows Expansion

### Added
- Dedicated `node-arm64` (`linux-arm64`) and Alpine `apk` (`linux-x64-musl`) Node-API prebuild jobs (`11b426e`).
- Arch Linux `pacman` (`pacman -Syu` + HTTP repo fix `093ad4e`) and Windows `.msix` MinGW DLL bundling.
