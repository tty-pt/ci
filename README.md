# tty-pt/ci

Shared GitHub Actions workflows, container/chroot builders, and packaging scripts for the `tty-pt` pure-C, WebAssembly, Node-API, and mobile ecosystem.

## Reusable Workflows

- **`.github/workflows/all-in-one.yml`** — Primary 9-platform release pipeline (`deb`, `apk`, `rpm`, `pacman`, `brew` [arm64 + x86_64], `openbsd`, `winget` + Scoop, `android-lib`, `ios-lib` + SwiftPM XCFrameworks) plus colocated `@tty-pt/*` npm packaging and GitHub Releases.
- **`.github/workflows/npm.yml`** — Build-once, verify, and publish pipeline for `@tty-pt/*` npm packages (WebAssembly + up to 6 native Node-API prebuilds: `linux-x64`, `linux-arm64`, `linux-x64-musl`, `darwin-arm64`, `darwin-x64`, `win32-x64`), syncing canonical `include/` and `*.pc` files before `npm pack`, attaching verified tarballs to GitHub Releases, publishing to the self-hosted registry at `https://tty.pt/npm/`, and best-effort mirroring to `registry.npmjs.org`.
- **`.github/workflows/mobile.yml`** — End-to-end Android (APK/AAB) and iOS (IPA/XCFramework) embedded app packaging and smoke testing (`embed/`, `mobile/`).
- **`.github/workflows/docs.yml`** — Reusable software documentation & Doxygen `man(3)` publisher (`.ttypt-docs`) uploading public or gated (`private`/`group`/`users`/`bark_app`, `0750`) docs to `tty.pt:/var/www/var/software/<slug>`.
- **`.github/workflows/aur.yml`** — Arch User Repository (`aur/`) synchronization.

## Composite Actions

- **`test/`** — Native test runner with submodule checkout and upstream `tty-pt` dependency installation.
- **`package/`** — Per-platform packager (`deb`, `apk`, `rpm`, `pacman`, `brew`, `openbsd`, `winget`, `android-lib`, `ios-lib`), Node-API prebuild builder (`scripts/build-node-addon.sh`), and single-job sequential macOS (`brew arm64` → `ios-lib` → `brew x86_64`) runner.
- **`publish/`** — Hardened SSH/SCP/rsync publisher with idempotent remote lock tokens, `scripts/ssh-retry.sh` backoff+jitter retry against `MaxStartups` contention, PID-qualified atomic OpenBSD `index.html`, version-sorted (`sort -V`/`sort -Vr`) Pacman `repo-add` / Winget `index.json` / Scoop manifests (`https://tty.pt/winget/scoop/`), and SwiftPM umbrella `Package.swift` generation (`https://tty.pt/ios/xcframework/`).
- **`release/`** — GitHub Release publisher using `scripts/release-notes.sh` to extract release notes from `CHANGELOG.md`.

## Key Scripts (`scripts/`)

- `ssh-retry.sh` / `test-ssh-retry.sh` — POSIX retry wrapper for transient SSH/SCP/rsync transport drops (`--stdin` heredoc replay, fail-fast on remote command errors).
- `publish-npm-static.sh` / `update-npm-packument.mjs` / `backfill-npm-static.sh` — Self-hosted static npm registry publisher (`https://tty.pt/npm/`).
- `build-node-addon.sh` / `verify-node-addon.mjs` — Portable Node-API prebuild compiler, DLL/dylib bundler, and clean-install verifier.
- `package-android-lib.sh` / `package-ios-lib.sh` / `build-deps.sh` — Cross-compiled static C library & universal XCFramework builders (`arm64-v8a`, `x86_64`, `arm64`, `sim-arm64`, `sim-x86_64`, plus static `libpng`/`freetype` sysroots).
- `publish-software-docs.sh` / `test-publish-software-docs.sh` — `.ttypt-docs` & Doxygen `man(3)` publisher supporting public and ACL-gated (`private`/`group`/`users`/`bark_app`, `0750`) docs with remote ACL preservation.
- `release-notes.sh` / `test-release-notes.sh` — Keep a Changelog section extractor for GitHub Release bodies.

## Repository Layout & Install Docs

- **`docker/`** — Container build environments (`pkg-ubuntu`, `pkg-alpine`, `pkg-rocky`, `pkg-arch`, `pkg-msys`).
- **`docs/install.md`** — End-user installation instructions for `apt`, `apk`, `rpm`, `pacman`, Homebrew, OpenBSD `pkg_add`, Windows `winget`/Scoop, Android/iOS/SwiftPM, and `https://tty.pt/npm/`.

## Verification

```sh
sh scripts/test-ssh-retry.sh
sh scripts/test-publish-software-docs.sh
bash scripts/test-release-notes.sh
node scripts/test-update-npm-packument.mjs
```

## License

BSD-2-Clause (see `LICENSE`).
