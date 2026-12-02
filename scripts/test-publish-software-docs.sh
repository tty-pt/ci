#!/bin/sh
# Unit tests for scripts/publish-software-docs.sh:
# - .ttypt-docs manifest parsing and 3-tier precedence (CLI > .ttypt-docs > auto-detect)
# - publish=0 opt-out and --force override
# - comments.txt preservation across republishes
# - repo_url=none suppression and explicit docs_dir isolation for proprietary repos
# - internal dev-doc exclusion (BUGS.md, PLAN.md, ROADMAP.md, AGENTS.md, etc.)
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
PUBLISH="$SCRIPT_DIR/publish-software-docs.sh"

TMP="$(mktemp -d /tmp/test-pub-docs-XXXXXX)"
trap 'rm -rf "$TMP"' EXIT INT TERM

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

assert_eq() {
	got="$1"
	want="$2"
	msg="$3"
	[ "$got" = "$want" ] || fail "$msg (got='$got', want='$want')"
}

# 1. Manifest reading + auto-detection + internal-doc filtering
SRC1="$TMP/samplelib"
DEST="$TMP/var-software"
mkdir -p "$SRC1/docs" "$SRC1/man" "$SRC1/include/ttypt"
cat > "$SRC1/.ttypt-docs" <<'EOF'
# Sample manifest
category = Data Engine
owner = "tty-pt"
doxygen = 0
EOF
cat > "$SRC1/README.md" <<'EOF'
# samplelib

> Fast **pure-C** sample library with [docs](docs/guide.md).

## Usage
EOF
printf 'BSD 2-Clause License\n' > "$SRC1/LICENSE"
printf '{"name":"samplelib","version":"2.3.4"}\n' > "$SRC1/package.json"
printf '# Guide\n\nPublic guide.\n' > "$SRC1/docs/guide.md"
printf '# Bugs\n\nInternal bug list.\n' > "$SRC1/BUGS.md"
printf '# Plan\n\nInternal plan.\n' > "$SRC1/docs/PLAN.md"
printf '.TH SAMPLE 3\n.SH NAME\nsample\n' > "$SRC1/man/sample.3"

sh "$PUBLISH" --src "$SRC1" --dest "$DEST" --no-reload >/dev/null
assert_eq "$(cat "$DEST/samplelib/id")" "samplelib" "id inferred from dir"
assert_eq "$(cat "$DEST/samplelib/title")" "samplelib" "title defaults to id"
assert_eq "$(cat "$DEST/samplelib/category")" "Data Engine" "category from .ttypt-docs"
assert_eq "$(cat "$DEST/samplelib/version")" "2.3.4" "version from package.json"
assert_eq "$(cat "$DEST/samplelib/license")" "BSD-2-Clause" "license from LICENSE"
assert_eq "$(cat "$DEST/samplelib/summary")" "Fast pure-C sample library with docs." "summary extracted from README tagline"
[ -f "$DEST/samplelib/docs/guide.md" ] || fail "missing public guide.md"
[ ! -f "$DEST/samplelib/docs/BUGS.md" ] || fail "BUGS.md leaked"
[ ! -f "$DEST/samplelib/docs/PLAN.md" ] || fail "PLAN.md leaked"
[ -f "$DEST/samplelib/man/sample.3" ] || fail "missing man/sample.3"
pass "manifest parsing, auto-detection, and dev-doc filtering"

# 2. comments.txt preservation + CLI override precedence
printf 'alice: Great library!\n' > "$DEST/samplelib/comments.txt"
sh "$PUBLISH" --src "$SRC1" --dest "$DEST" --category "Override Cat" --version "9.9.9" --no-reload >/dev/null
assert_eq "$(cat "$DEST/samplelib/category")" "Override Cat" "CLI category overrides .ttypt-docs"
assert_eq "$(cat "$DEST/samplelib/version")" "9.9.9" "CLI version overrides auto-detect"
assert_eq "$(cat "$DEST/samplelib/comments.txt")" "alice: Great library!" "comments.txt preserved on republish"
pass "comments.txt preservation and CLI precedence"

# 3. publish=0 opt-out and --force override
SRC2="$TMP/private-wip"
mkdir -p "$SRC2"
printf 'publish=0\ncategory=Internal\n' > "$SRC2/.ttypt-docs"
printf '# Private WIP\n' > "$SRC2/README.md"
sh "$PUBLISH" --src "$SRC2" --dest "$DEST" --no-reload >/dev/null
[ ! -d "$DEST/private-wip" ] || fail "publish=0 entry should have been skipped"
sh "$PUBLISH" --src "$SRC2" --dest "$DEST" --force --no-reload >/dev/null
[ -d "$DEST/private-wip" ] || fail "--force should publish publish=0 entry"
pass "publish=0 opt-out and --force override"

# 4. Proprietary manifest (repo_url=none, custom readme & docs_dir isolation)
SRC3="$TMP/proplib"
mkdir -p "$SRC3/docs/public/docs"
cat > "$SRC3/.ttypt-docs" <<'EOF'
id=proplib
title=PropLib Commercial
category=SDK
license=Proprietary
repo_url=none
readme=docs/public/README.md
docs_dir=docs/public/docs
doxygen=0
EOF
printf '# SECRET INTERNAL\n' > "$SRC3/README.md"
printf '# Secret Design\n' > "$SRC3/SECRET.md"
printf '# PropLib\n\n> Public commercial overview.\n' > "$SRC3/docs/public/README.md"
printf '# Getting Started\n' > "$SRC3/docs/public/docs/start.md"

sh "$PUBLISH" --src "$SRC3" --dest "$DEST" --no-reload >/dev/null
assert_eq "$(cat "$DEST/proplib/repo_url")" "" "repo_url=none clears repo_url"
assert_eq "$(cat "$DEST/proplib/license")" "Proprietary" "proprietary license"
grep -q "Public commercial overview" "$DEST/proplib/README.md" || fail "wrong README staged"
[ -f "$DEST/proplib/docs/start.md" ] || fail "missing public docs_dir file"
[ ! -f "$DEST/proplib/docs/SECRET.md" ] || fail "root SECRET.md leaked when explicit docs_dir set"
pass "proprietary manifest isolation"

# 5. Gated docs (private, group, users, bark_app, 0750/0640 mode, ACL preservation)
SRC4="$TMP/gatedlib"
mkdir -p "$SRC4/docs"
cat > "$SRC4/.ttypt-docs" <<'EOF'
id=gatedlib
title=GatedLib
category=SDK
owner=quirinpa
license=Proprietary
repo_url=none
private=1
group=gated
users=alice, bob
bark_app=gated-app
doxygen=0
EOF
printf 'Proprietary — All Rights Reserved.\n' > "$SRC4/LICENSE"
printf '# GatedLib\n\n> Restricted library docs.\n' > "$SRC4/README.md"
printf '# Guide\n\nPrivate guide.\n' > "$SRC4/docs/guide.md"

sh "$PUBLISH" --src "$SRC4" --dest "$DEST" --no-reload >/dev/null
[ -f "$DEST/gatedlib/private" ] || fail "missing private marker"
assert_eq "$(cat "$DEST/gatedlib/group")" "gated" "group file written"
assert_eq "$(cat "$DEST/gatedlib/bark_app")" "gated-app" "bark_app file written"
assert_eq "$(tr '\n' ',' < "$DEST/gatedlib/users")" "alice,bob," "users seeded from manifest"
dir_perm="$(stat -c '%a' "$DEST/gatedlib")"
file_perm="$(stat -c '%a' "$DEST/gatedlib/README.md")"
assert_eq "$dir_perm" "750" "private dir mode must be 750"
assert_eq "$file_perm" "640" "private file mode must be 640"

# Operator edits server-side users file; republish preserves it
printf 'alice\ncharlie\n' > "$DEST/gatedlib/users"
sh "$PUBLISH" --src "$SRC4" --dest "$DEST" --no-reload >/dev/null
assert_eq "$(tr '\n' ',' < "$DEST/gatedlib/users")" "alice,charlie," "operator-managed users preserved on republish"
assert_eq "$(stat -c '%a' "$DEST/gatedlib/users")" "640" "preserved users file keeps 640 mode"

# --overwrite-acl resets users from manifest/CLI
sh "$PUBLISH" --src "$SRC4" --dest "$DEST" --users "dave" --overwrite-acl --no-reload >/dev/null
assert_eq "$(tr '\n' ',' < "$DEST/gatedlib/users")" "dave," "--overwrite-acl replaces users"
pass "gated docs ACL files, 0750/0640 permissions, and server-side ACL preservation"

echo "=== All publish-software-docs tests PASS ==="
