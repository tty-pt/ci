#!/bin/sh
# Backfill existing public @tty-pt/* packages from registry.npmjs.org into
# the self-hosted static npm registry at https://<HOST>/npm/.
#
# Uses anonymous public reads from registry.npmjs.org (no npm login/token)
# and delegates each tarball to scripts/publish-npm-static.sh.
#
# Required env:
#   HOST     remote hostname (e.g. tty.pt)
#   USER     remote SSH username
#   SSH_KEY  private SSH key contents (or SSH_KEY_FILE path to key file)
#
# Optional env:
#   SCOPE        npm scope to mirror (default: @tty-pt)
#   MAINTAINER   npmjs maintainer username to query (default: quirinpa)
#   PACKAGES     space-separated explicit package list (skips maintainer search)
#   REMOTE_ROOT  passed through to publish-npm-static.sh (default: /var/www/htdocs/npm)
#   BASE_URL     passed through to publish-npm-static.sh (default: https://<HOST>/npm)

set -eu

: "${HOST:?HOST is required}"
: "${USER:?USER is required}"
if [ -z "${SSH_KEY:-}" ] && [ -n "${SSH_KEY_FILE:-}" ]; then
  SSH_KEY="$(cat "$SSH_KEY_FILE")"
  export SSH_KEY
fi
: "${SSH_KEY:?SSH_KEY (or SSH_KEY_FILE) is required}"

SCOPE="${SCOPE:-@tty-pt}"
MAINTAINER="${MAINTAINER:-quirinpa}"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
PUBLISHER="$SCRIPT_DIR/publish-npm-static.sh"

[ -f "$PUBLISHER" ] || { echo "❌ Missing $PUBLISHER" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM

if [ -n "${PACKAGES:-}" ]; then
  printf '%s\n' $PACKAGES > "$WORK/packages.txt"
else
  echo "🔎 Listing public packages for maintainer:${MAINTAINER} (${SCOPE}/*)..."
  curl -fsSL "https://registry.npmjs.org/-/v1/search?text=maintainer:${MAINTAINER}&size=250" \
    | node -e "
        const fs = require('fs');
        const scope = process.argv[1];
        const d = JSON.parse(fs.readFileSync(0, 'utf8'));
        for (const o of d.objects || []) {
          const name = o.package && o.package.name;
          if (name && (!scope || name.startsWith(scope + '/'))) console.log(name);
        }
      " "$SCOPE" | sort -u > "$WORK/packages.txt"
fi

total="$(wc -l < "$WORK/packages.txt" | tr -d ' ')"
echo "📦 Backfilling $total package(s) into https://${HOST}/npm/..."

ok=0
fail=0
while IFS= read -r pkg; do
  [ -n "$pkg" ] || continue
  encoded="$(printf '%s' "$pkg" | sed 's|/|%2f|g')"
  meta_json="$WORK/meta.json"
  if ! curl -fsSL "https://registry.npmjs.org/${encoded}/latest" -o "$meta_json"; then
    echo "⚠️ Failed to fetch metadata for $pkg" >&2
    fail=$((fail + 1))
    continue
  fi
  tarball_url="$(node -e "const d=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8')); console.log((d.dist&&d.dist.tarball)||'')" "$meta_json")"
  ver="$(node -e "const d=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8')); console.log(d.version||'')" "$meta_json")"
  if [ -z "$tarball_url" ] || [ -z "$ver" ]; then
    echo "⚠️ Missing dist.tarball or version for $pkg" >&2
    fail=$((fail + 1))
    continue
  fi
  # Match `npm pack` filename convention: @scope/name -> scope-name-ver.tgz
  safe_name="$(printf '%s' "$pkg" | sed 's|^@||; s|/|-|g')"
  tgz="$WORK/${safe_name}-${ver}.tgz"
  if ! curl -fsSL "$tarball_url" -o "$tgz"; then
    echo "⚠️ Failed to download $tarball_url" >&2
    fail=$((fail + 1))
    continue
  fi
  if TGZ="$tgz" sh "$PUBLISHER"; then
    ok=$((ok + 1))
  else
    echo "❌ Failed to publish $pkg@$ver" >&2
    fail=$((fail + 1))
  fi
  rm -f "$tgz" "$meta_json"
done < "$WORK/packages.txt"

echo "🏁 Backfill complete: $ok succeeded, $fail failed (out of $total)"
[ "$fail" -eq 0 ]
