#!/bin/bash
set -e

GADGET_DIR="/sys/kernel/config/usb_gadget/rockchip"
FFS_DIR="/dev/usb-ffs/adb"

stop_adb() {
    if [ -d "$GADGET_DIR" ]; then
        echo "" > "$GADGET_DIR/UDC" 2>/dev/null || true
        rm -f "$GADGET_DIR/configs/b.1/ffs.adb"
        rmdir "$GADGET_DIR/configs/b.1/strings/0x409" 2>/dev/null || true
        rmdir "$GADGET_DIR/configs/b.1" 2>/dev/null || true
        rmdir "$GADGET_DIR/functions/ffs.adb" 2>/dev/null || true
        rmdir "$GADGET_DIR/strings/0x409" 2>/dev/null || true
        rmdir "$GADGET_DIR" 2>/dev/null || true
    fi
    umount "$FFS_DIR" 2>/dev/null || true
}

if [ "$1" = "stop" ]; then
    killall adbd 2>/dev/null || true
    stop_adb
    exit 0
fi

modprobe libcomposite 2>/dev/null || true
mountpoint -q /sys/kernel/config || mount -t configfs none /sys/kernel/config

stop_adb

UDC_DEV=$(ls /sys/class/udc | head -n 1)
if [ -z "$UDC_DEV" ]; then
    echo "Error: No UDC device found in /sys/class/udc" >&2
    exit 1
fi

mkdir -p "$GADGET_DIR"
echo 0x2207 > "$GADGET_DIR/idVendor"
echo 0x0006 > "$GADGET_DIR/idProduct"
echo 0x0200 > "$GADGET_DIR/bcdUSB"

mkdir -p "$GADGET_DIR/strings/0x409"
echo "Rockchip" > "$GADGET_DIR/strings/0x409/manufacturer"
echo "RK3568" > "$GADGET_DIR/strings/0x409/product"
SERIAL=$(cat /proc/device-tree/serial-number 2>/dev/null | tr -dc '[:alnum:]')
[ -n "$SERIAL" ] || SERIAL="0123456789ABCDEF"
echo "$SERIAL" > "$GADGET_DIR/strings/0x409/serialnumber"

mkdir -p "$GADGET_DIR/configs/b.1/strings/0x409"
echo "adb" > "$GADGET_DIR/configs/b.1/strings/0x409/configuration"
echo 500 > "$GADGET_DIR/configs/b.1/MaxPower"

mkdir -p "$GADGET_DIR/functions/ffs.adb"
ln -s "$GADGET_DIR/functions/ffs.adb" "$GADGET_DIR/configs/b.1/ffs.adb"

mkdir -p "$FFS_DIR"
mount -t functionfs adb "$FFS_DIR"

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
export ADB_SHELL=/bin/bash

/usr/local/bin/adbd &
ADBD_PID=$!

for i in $(seq 1 30); do
    [ -e "$FFS_DIR/ep1" ] && break
    sleep 0.1
done

echo "$UDC_DEV" > "$GADGET_DIR/UDC"
wait "$ADBD_PID"
