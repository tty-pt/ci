#!/bin/sh
# Publish a verified npm tarball into the self-hosted static registry at
# https://<HOST>/npm/ (served directly by axil on OpenBSD/Linux).
#
# Required env:
#   TGZ      path to verified *.tgz produced by `npm pack`
#   HOST     remote hostname (e.g. tty.pt)
#   USER     remote SSH username
#
# Optional env:
#   SSH_KEY      private SSH key contents (if omitted, uses ssh-agent / default SSH auth)
#   REMOTE_ROOT  remote filesystem root (default: /var/www/htdocs/npm)
#   BASE_URL     public registry base URL (default: https://<HOST>/npm)

set -eu

: "${TGZ:?TGZ is required}"
: "${HOST:?HOST is required}"
: "${USER:?USER is required}"

REMOTE_ROOT="${REMOTE_ROOT:-/var/www/htdocs/npm}"
BASE_URL="${BASE_URL:-https://${HOST}/npm}"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
UPDATER="$SCRIPT_DIR/update-npm-packument.mjs"
SSH_RETRY="$SCRIPT_DIR/ssh-retry.sh"

[ -f "$TGZ" ] || { echo "❌ Tarball not found: $TGZ" >&2; exit 1; }
[ -f "$UPDATER" ] || { echo "❌ Packument updater not found: $UPDATER" >&2; exit 1; }

WORK="$(mktemp -d)"
LOCK_ACQUIRED=0
LOCK_TOKEN="${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-0}-$$"
SSH_CFG="$WORK/ssh_config"

cleanup() {
  rc=$?
  if [ "$LOCK_ACQUIRED" -eq 1 ] && [ -f "$SSH_CFG" ]; then
    echo "🔓 Releasing remote npm registry lock..."
    sh "$SSH_RETRY" --stdin ssh -F "$SSH_CFG" "$HOST" sh -s -- "$REMOTE_ROOT" "$LOCK_TOKEN" <<'EOF_UNLOCK' || true
      set -eu
      root="$1"
      tok="$2"
      cd "$root" || exit 0
      cur="$(cat publish.lock/token 2>/dev/null || echo none)"
      if [ "$cur" = "$tok" ]; then
        rm -rf publish.lock
        echo "released (owner $cur)" >&2
      else
        echo "not releasing: held by '$cur', not '$tok'" >&2
      fi
EOF_UNLOCK
  fi
  rm -rf "$WORK"
  exit "$rc"
}
trap cleanup EXIT INT TERM

# Validate tarball and extract package coordinates locally before touching SSH.
node "$UPDATER" \
  --tgz "$TGZ" \
  --base-url "$BASE_URL" \
  --out "$WORK/preview.json" \
  --meta "$WORK/meta.env"

# shellcheck disable=SC1091
. "$WORK/meta.env"
echo "📦 Self-hosted npm publish: ${PKG_NAME}@${PKG_VERSION} -> ${BASE_URL}/ (${TGZ_NAME})"

# Prepare isolated SSH config (uses SSH_KEY in CI, or ssh-agent locally when unset).
umask 077
if [ -n "${SSH_KEY:-}" ]; then
  printf '%s\n' "$SSH_KEY" > "$WORK/id_ed25519"
  chmod 600 "$WORK/id_ed25519"
  cat > "$SSH_CFG" <<EOF
Host $HOST
  HostName $HOST
  User $USER
  IdentityFile $WORK/id_ed25519
  IdentitiesOnly yes
  UserKnownHostsFile /dev/null
  StrictHostKeyChecking no
  LogLevel ERROR
  BatchMode yes
  ConnectTimeout 15
  ConnectionAttempts 3
  ServerAliveInterval 15
  ServerAliveCountMax 4
EOF
else
  cat > "$SSH_CFG" <<EOF
Host $HOST
  HostName $HOST
  User $USER
  UserKnownHostsFile /dev/null
  StrictHostKeyChecking no
  LogLevel ERROR
  BatchMode yes
  ConnectTimeout 15
  ConnectionAttempts 3
  ServerAliveInterval 15
  ServerAliveCountMax 4
EOF
fi
chmod 600 "$SSH_CFG"
umask 022

# Ensure remote root exists and acquire atomic publish.lock.
echo "🔒 Acquiring remote lock on ${HOST}:${REMOTE_ROOT}..."
sh "$SSH_RETRY" --stdin ssh -F "$SSH_CFG" "$HOST" sh -s -- "$REMOTE_ROOT" "$LOCK_TOKEN" <<'EOF_LOCK'
  set -eu
  root="$1"
  tok="$2"
  if ! mkdir -p "$root" 2>/dev/null; then
    echo "❌ Cannot create $root on host. Ask admin to run:" >&2
    echo "   doas mkdir -p $root && doas chown $(id -un) $root" >&2
    exit 1
  fi
  cd "$root"
  if [ "$(cat publish.lock/token 2>/dev/null || echo none)" = "$tok" ]; then
    echo "✅ Remote npm lock already held by us"
    exit 0
  fi
  tries=0
  while ! mkdir publish.lock 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -gt 300 ]; then
      echo "❌ Timed out waiting for npm publish.lock (10 min)" >&2
      ls -la publish.lock >&2 || true
      cat publish.lock/pid 2>/dev/null >&2 || true
      exit 1
    fi
    if [ -d publish.lock ] && [ -n "$(find publish.lock -mmin +30 2>/dev/null)" ]; then
      holder="$(cat publish.lock/pid 2>/dev/null || echo unknown)"
      echo "⚠️ Breaking stale npm publish.lock (>30 min, holder $holder)" >&2
      rm -rf publish.lock
      continue
    fi
    if [ $((tries % 30)) -eq 0 ]; then
      holder="$(cat publish.lock/pid 2>/dev/null || echo unknown)"
      echo "… still waiting ($((tries * 2))s, holder $holder)" >&2
    fi
    sleep 2
  done
  printf '%s\n' "$$" > publish.lock/pid
  printf '%s\n' "$tok" > publish.lock/token
  echo "✅ Remote npm lock acquired"
EOF_LOCK
LOCK_ACQUIRED=1

# Ensure target subdirectories exist on remote host.
remote_pkg_dir="$REMOTE_ROOT"
if [ -n "$PKG_SCOPE" ]; then
  remote_pkg_dir="$REMOTE_ROOT/$PKG_SCOPE"
fi
sh "$SSH_RETRY" ssh -n -F "$SSH_CFG" "$HOST" "mkdir -p '$REMOTE_ROOT/-' '$remote_pkg_dir'"

# Pull existing packument (if this package was published before) so we merge versions.
# Distinguish missing remote file (exit 42) from transient SSH transport failure (exit 255, retried).
fetch_rc=0
sh "$SSH_RETRY" ssh -n -F "$SSH_CFG" "$HOST" "if [ -f '$REMOTE_ROOT/$PKG_REL' ]; then cat '$REMOTE_ROOT/$PKG_REL'; else exit 42; fi" > "$WORK/existing.json" || fetch_rc=$?
if [ "$fetch_rc" -eq 0 ]; then
  echo "📄 Loaded existing packument for ${PKG_NAME}"
elif [ "$fetch_rc" -eq 42 ]; then
  echo "📄 Creating new packument for ${PKG_NAME}"
  rm -f "$WORK/existing.json"
else
  echo "❌ Failed to check existing packument for ${PKG_NAME} (exit $fetch_rc)" >&2
  exit "$fetch_rc"
fi

if [ -f "$WORK/existing.json" ]; then
  node "$UPDATER" \
    --tgz "$TGZ" \
    --base-url "$BASE_URL" \
    --existing "$WORK/existing.json" \
    --out "$WORK/packument.json" \
    --meta "$WORK/meta.env"
else
  node "$UPDATER" \
    --tgz "$TGZ" \
    --base-url "$BASE_URL" \
    --out "$WORK/packument.json" \
    --meta "$WORK/meta.env"
fi

# Compute tarball sha256 and upload tarball + atomic packument.
cp "$TGZ" "$WORK/$TGZ_NAME"
(cd "$WORK" && sha256sum "$TGZ_NAME" > "${TGZ_NAME}.sha256")

sh "$SSH_RETRY" scp -F "$SSH_CFG" "$WORK/$TGZ_NAME" "$WORK/${TGZ_NAME}.sha256" "${HOST}:${REMOTE_ROOT}/-/"
sh "$SSH_RETRY" scp -F "$SSH_CFG" "$WORK/packument.json" "${HOST}:${REMOTE_ROOT}/${PKG_REL}.tmp"

sh "$SSH_RETRY" --stdin ssh -F "$SSH_CFG" "$HOST" sh -s -- "$REMOTE_ROOT" "$PKG_REL" "$TGZ_NAME" "$BASE_URL" <<'EOF_COMMIT'
  set -eu
  root="$1"
  rel="$2"
  tgz="$3"
  base_url="$4"

  chmod 644 "$root/-/$tgz" "$root/-/${tgz}.sha256" "$root/${rel}.tmp"
  mv -f "$root/${rel}.tmp" "$root/${rel}"

  cd "$root"
  {
    echo "<!DOCTYPE html><html><head><title>Index of /npm/</title></head><body>"
    echo "<h1>tty.pt static npm registry</h1>"
    echo "<pre>npm config set @tty-pt:registry ${base_url}/</pre><hr><pre>"
    echo "## Packages"
    for f in @*/* *; do
      [ -f "$f" ] || continue
      case "$f" in index.html|index.html.tmp|*.tmp|*.sha256) continue ;; esac
      printf '<a href="./%s">%s</a>\n' "$f" "$f"
    done
    echo ""
    echo "## Tarballs"
    for f in -/*.tgz; do
      [ -f "$f" ] || continue
      printf '<a href="./%s">%s</a>\n' "$f" "$f"
    done
    echo "</pre><hr></body></html>"
  } > index.html.tmp
  chmod 644 index.html.tmp
  mv -f index.html.tmp index.html
EOF_COMMIT

echo "✅ Published ${PKG_NAME}@${PKG_VERSION} to ${BASE_URL}/${PKG_REL}"
