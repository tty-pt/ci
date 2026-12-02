#!/bin/sh
# Retry transient SSH/SCP/rsync transport failures caused by sshd MaxStartups
# contention when multiple release pipelines publish concurrently.
#
# Usage:
#   ssh-retry.sh [--stdin] <ssh|scp|rsync> [args...]
#
# Options:
#   --stdin   Buffer stdin into a temporary file once and replay it on retries
#             (required when piping a heredoc/script into `ssh`).
#             Without --stdin, stdin is redirected from /dev/null so callers in
#             loops never lose input.
#
# Environment:
#   SSH_RETRY_MAX   Max attempts (default: 6)
#   SSH_RETRY_BASE  Base backoff seconds per attempt (default: 2; 0 for tests)
#
# Retry policy (fail-fast on real command/remote errors):
#   ssh   : retry ONLY on exit 255 (SSH transport/handshake/connection failure)
#   scp   : retry on exit 1 or 255 (OpenSSH scp maps transport drops to 1/255)
#   rsync : retry on exit 10, 12, 30, 35, 255 (socket/protocol/timeout/rsh)
#   other : retry on exit 255

set -eu

USE_STDIN=0
if [ "${1:-}" = "--stdin" ]; then
  USE_STDIN=1
  shift
fi

if [ "$#" -lt 1 ]; then
  echo "Usage: ssh-retry.sh [--stdin] <ssh|scp|rsync> [args...]" >&2
  exit 2
fi

MAX="${SSH_RETRY_MAX:-6}"
BASE="${SSH_RETRY_BASE:-2}"
TOOL="$(basename -- "$1")"

STDIN_BUF=""
if [ "$USE_STDIN" -eq 1 ]; then
  STDIN_BUF="$(mktemp)"
  trap 'rm -f "$STDIN_BUF"' EXIT INT TERM
  cat > "$STDIN_BUF"
fi

should_retry() {
  _tool="$1"
  _rc="$2"
  case "$_tool" in
    ssh)
      [ "$_rc" -eq 255 ]
      ;;
    scp)
      [ "$_rc" -eq 1 ] || [ "$_rc" -eq 255 ]
      ;;
    rsync)
      case "$_rc" in
        10|12|30|35|255) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    *)
      [ "$_rc" -eq 255 ]
      ;;
  esac
}

attempt=1
while :; do
  rc=0
  if [ "$USE_STDIN" -eq 1 ]; then
    "$@" < "$STDIN_BUF" || rc=$?
  else
    "$@" < /dev/null || rc=$?
  fi

  if [ "$rc" -eq 0 ]; then
    exit 0
  fi

  if ! should_retry "$TOOL" "$rc"; then
    exit "$rc"
  fi

  if [ "$attempt" -ge "$MAX" ]; then
    echo "❌ $TOOL failed after $MAX attempts (last exit $rc)" >&2
    exit "$rc"
  fi

  if [ "$BASE" -gt 0 ]; then
    jitter=$(( ($$ + attempt * 7) % 4 ))
    delay=$(( BASE * attempt + jitter ))
    echo "⚠️ $TOOL transport failure (exit $rc, attempt $attempt/$MAX); retrying in ${delay}s..." >&2
    sleep "$delay"
  else
    echo "⚠️ $TOOL transport failure (exit $rc, attempt $attempt/$MAX); retrying..." >&2
  fi

  attempt=$((attempt + 1))
done
