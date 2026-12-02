#!/bin/sh
# RTL8822CS BT (uart H5/serdev): built-in hci_uart probes before rootfs, so
# firmware load fails once; rebind after firmware is available.
set -eu

COMPAT=/proc/device-tree/soc/serial@2c140000/bluetooth/compatible
SERDEV=serial0-0
DRV=/sys/bus/serial/drivers/hci_uart_h5
FW=/lib/firmware/rtl_bt/rtl8822cs_fw.bin

[ -f "$COMPAT" ] || exit 0
grep -qa 'realtek,rtl8822cs-bt' "$COMPAT" 2>/dev/null || exit 0
[ -e "$DRV" ] || exit 0
[ -f "$FW" ] || exit 1

# Already UP with a real BD_ADDR → nothing to do.
if hciconfig hci0 2>/dev/null | grep -q 'UP RUNNING'; then
	addr=$(hciconfig hci0 2>/dev/null | awk '/BD Address/{print $3}')
	[ -n "$addr" ] && [ "$addr" != "00:00:00:00:00:00" ] && exit 0
fi

if [ -e "$DRV/$SERDEV" ]; then
	echo "$SERDEV" > "$DRV/unbind" 2>/dev/null || true
	sleep 1
fi
echo "$SERDEV" > "$DRV/bind"

# Give firmware download a moment, then bring BlueZ up.
sleep 2
timeout 10 systemctl try-restart bluetooth 2>/dev/null || true
exit 0
