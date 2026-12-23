#!/bin/bash
set -e

for i in $(seq 1 30); do
    compgen -G "/sys/bus/sdio/drivers/aicbsp_sdio/mmc*" >/dev/null && break
    sleep 0.5
done

sleep 2

exec /usr/bin/env hciattach -n -s 1500000 /dev/ttyS1 any 1500000 flow nosleep