#!/bin/sh

LOCK_FILE="/run/rknn_server_loop.lock"
LOG_FILE="/var/log/rknn_server.log"
BIN="/usr/bin/rknn_server"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root to avoid permission conflicts with adbd." >&2
  exit 1
fi

exec 9>"$LOCK_FILE"
flock -n 9 || exit 0

child_pid=""
cleanup() {
  if [ -n "$child_pid" ]; then
    kill "$child_pid" 2>/dev/null
    wait "$child_pid" 2>/dev/null
  fi
  exit 0
}
trap cleanup INT TERM

while true
do
  if ! pgrep -x rknn_server >/dev/null 2>&1; then
    "$BIN" </dev/null >"$LOG_FILE" 2>&1 9>&- &
    child_pid=$!
    wait "$child_pid"
    child_pid=""
  fi
  sleep 2 9>&- &
  child_pid=$!
  wait "$child_pid"
  child_pid=""
done
