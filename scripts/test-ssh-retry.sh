#!/bin/sh
# Unit tests for scripts/ssh-retry.sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
RETRY="$SCRIPT_DIR/ssh-retry.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1" >&2; }

# Create mock binaries in $TMP/bin
mkdir -p "$TMP/bin"

cat <<'MOCK' > "$TMP/bin/ssh"
#!/bin/sh
count_file="$MOCK_STATE/count"
c=0
[ -f "$count_file" ] && c="$(cat "$count_file")"
c=$((c + 1))
echo "$c" > "$count_file"
if [ -n "${MOCK_CAPTURE_STDIN:-}" ]; then
  cat > "$MOCK_CAPTURE_STDIN.$c"
fi
rc="$(echo "$MOCK_CODES" | awk -v n="$c" '{print $n}')"
exit "${rc:-0}"
MOCK
chmod +x "$TMP/bin/ssh"
cp "$TMP/bin/ssh" "$TMP/bin/scp"
cp "$TMP/bin/ssh" "$TMP/bin/rsync"

export PATH="$TMP/bin:$PATH"
export SSH_RETRY_BASE=0

# Test 1: ssh retries exit 255 and succeeds on 3rd attempt
mkdir -p "$TMP/t1"
if MOCK_STATE="$TMP/t1" MOCK_CODES="255 255 0" SSH_RETRY_MAX=5 sh "$RETRY" ssh host true 2>/dev/null; then
  [ "$(cat "$TMP/t1/count")" = "3" ] && ok "ssh retries exit 255 until success" || fail "expected 3 calls, got $(cat "$TMP/t1/count")"
else
  fail "ssh should have succeeded on attempt 3"
fi

# Test 2: ssh fails fast on non-255 remote command error (exit 42)
mkdir -p "$TMP/t2"
rc=0
MOCK_STATE="$TMP/t2" MOCK_CODES="42 0" SSH_RETRY_MAX=5 sh "$RETRY" ssh host false 2>/dev/null || rc=$?
if [ "$rc" -eq 42 ] && [ "$(cat "$TMP/t2/count")" = "1" ]; then
  ok "ssh fails fast on non-255 exit code (42)"
else
  fail "expected rc=42 count=1, got rc=$rc count=$(cat "$TMP/t2/count")"
fi

# Test 3: --stdin replays heredoc payload verbatim across retries
mkdir -p "$TMP/t3"
if MOCK_STATE="$TMP/t3" MOCK_CODES="255 255 0" MOCK_CAPTURE_STDIN="$TMP/t3/in" SSH_RETRY_MAX=4 \
  sh "$RETRY" --stdin ssh host sh <<'EOF_PAYLOAD' 2>/dev/null
line1=hello
line2="world 123"
EOF_PAYLOAD
then
  expected="$(printf 'line1=hello\nline2="world 123"\n')"
  got1="$(cat "$TMP/t3/in.1")"
  got3="$(cat "$TMP/t3/in.3")"
  if [ "$got1" = "$expected" ] && [ "$got3" = "$expected" ] && [ "$(cat "$TMP/t3/count")" = "3" ]; then
    ok "--stdin replays heredoc verbatim across retries"
  else
    fail "--stdin payload mismatch across retries"
  fi
else
  fail "--stdin retry test failed"
fi

# Test 4: scp retries exit 1 and 255, fails fast on exit 2
mkdir -p "$TMP/t4a"
if MOCK_STATE="$TMP/t4a" MOCK_CODES="1 255 0" SSH_RETRY_MAX=5 sh "$RETRY" scp a host:b 2>/dev/null; then
  [ "$(cat "$TMP/t4a/count")" = "3" ] && ok "scp retries exit 1 and 255" || fail "scp count mismatch"
else
  fail "scp should have succeeded on attempt 3"
fi
mkdir -p "$TMP/t4b"
rc=0
MOCK_STATE="$TMP/t4b" MOCK_CODES="2 0" SSH_RETRY_MAX=5 sh "$RETRY" scp a host:b 2>/dev/null || rc=$?
if [ "$rc" -eq 2 ] && [ "$(cat "$TMP/t4b/count")" = "1" ]; then
  ok "scp fails fast on exit 2"
else
  fail "scp exit 2 expected rc=2 count=1, got rc=$rc count=$(cat "$TMP/t4b/count")"
fi

# Test 5: rsync retries exit 12 and 255, fails fast on exit 23
mkdir -p "$TMP/t5a"
if MOCK_STATE="$TMP/t5a" MOCK_CODES="12 255 0" SSH_RETRY_MAX=5 sh "$RETRY" rsync -avz a host:b 2>/dev/null; then
  [ "$(cat "$TMP/t5a/count")" = "3" ] && ok "rsync retries exit 12 and 255" || fail "rsync count mismatch"
else
  fail "rsync should have succeeded on attempt 3"
fi
mkdir -p "$TMP/t5b"
rc=0
MOCK_STATE="$TMP/t5b" MOCK_CODES="23 0" SSH_RETRY_MAX=5 sh "$RETRY" rsync -avz a host:b 2>/dev/null || rc=$?
if [ "$rc" -eq 23 ] && [ "$(cat "$TMP/t5b/count")" = "1" ]; then
  ok "rsync fails fast on exit 23"
else
  fail "rsync exit 23 expected rc=23 count=1, got rc=$rc count=$(cat "$TMP/t5b/count")"
fi

# Test 6: exhaustion returns original exit code
mkdir -p "$TMP/t6"
rc=0
MOCK_STATE="$TMP/t6" MOCK_CODES="255 255 255" SSH_RETRY_MAX=3 sh "$RETRY" ssh host true 2>/dev/null || rc=$?
if [ "$rc" -eq 255 ] && [ "$(cat "$TMP/t6/count")" = "3" ]; then
  ok "exhaustion returns exit 255 after max attempts"
else
  fail "exhaustion expected rc=255 count=3, got rc=$rc count=$(cat "$TMP/t6/count")"
fi

echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
