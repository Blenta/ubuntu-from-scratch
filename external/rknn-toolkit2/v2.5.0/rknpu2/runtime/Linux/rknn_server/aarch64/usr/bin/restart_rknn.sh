#!/bin/sh

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root to avoid permission conflicts with adbd." >&2
  exit 1
fi

killall -TERM start_rknn.sh >/dev/null 2>&1 || true
i=0
while pgrep -x start_rknn.sh >/dev/null 2>&1 && [ "$i" -lt 5 ]; do
  sleep 1
  i=$((i + 1))
done
killall -KILL start_rknn.sh >/dev/null 2>&1 || true

killall -TERM rknn_server >/dev/null 2>&1 || true
i=0
while pgrep -x rknn_server >/dev/null 2>&1 && [ "$i" -lt 3 ]; do
  sleep 1
  i=$((i + 1))
done
killall -KILL rknn_server >/dev/null 2>&1 || true

nohup /usr/bin/start_rknn.sh </dev/null >/dev/null 2>&1 &
