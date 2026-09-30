#!/bin/bash
# UWE5621DS Bluetooth: hciattach + BlueZ/legacy LE setup.
# pskey/RF calibration runs in kernel (hci_uart / hci_sprd_calib).
set -e

MOD_DIR="/lib/modules/$(uname -r)/kernel/drivers/net/wireless/uwe5621ds/tty-sdio"
BT_NAME="lubancat"

bt_full_reset() {
	timeout 10 systemctl stop bluetooth 2>/dev/null || true
	pkill -x hciattach 2>/dev/null || true
	timeout 5 hciconfig hci0 down 2>/dev/null || true
	for name in /sys/class/rfkill/rfkill*/name; do
		[ -f "$name" ] || continue
		grep -q bluetooth "$name" || continue
		dir=$(dirname "$name")
		echo 1 > "$dir/soft"
		sleep 1
		echo 0 > "$dir/soft"
	done
	sleep 1
}

wait_for_wifi_cp() {
	local i
	for i in $(seq 1 60); do
		if dmesg 2>/dev/null | grep -q 'sprdwl:FW-set MAC address'; then
			return 0
		fi
		[ -f /lib/firmware/unisoc_wifi_mac.txt ] && return 0
		sleep 1
	done
	echo "WARN: WiFi CP not ready, continuing anyway"
}

wait_before_bt_attach() {
	local i uptime_s
	uptime_s=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
	wait_for_wifi_cp
	if [ "$uptime_s" -lt 180 ]; then
		# Cold boot: Marlin BT HCI lags WiFi FW by ~60s.
		for i in $(seq 1 12); do
			sleep 5
		done
	else
		# Service restart after rfkill: CP BT needs recovery time.
		for i in $(seq 1 6); do
			sleep 5
		done
	fi
}

wait_for_kernel_bt_init() {
	local i dmesg_mark="${1:-0}"
	for i in $(seq 1 240); do
		if dmesg 2>/dev/null | tail -n +"$((dmesg_mark + 1))" | grep -q 'sprd: pskey + RF + enable loaded'; then
			return 0
		fi
		sleep 0.5
	done
	echo "ERROR: kernel BT calibration incomplete; check: dmesg | grep sprd"
	exit 1
}

wait_for_hci_mgmt() {
	local i
	for i in $(seq 1 15); do
		if btmgmt info 2>/dev/null | grep -q 'Primary controller'; then
			return 0
		fi
		sleep 1
	done
	return 1
}

wait_for_bluetoothctl() {
	local i
	for i in $(seq 1 15); do
		if timeout 3 bluetoothctl list 2>/dev/null | grep -q '^Controller '; then
			return 0
		fi
		sleep 1
	done
	return 1
}

adapter_dbus_path() {
	timeout 3 bluetoothctl list 2>/dev/null | awk '/^Controller/{print $2; exit}'
}

bt_pairable_yes() {
	timeout 3 bluetoothctl show 2>/dev/null | grep -q 'Pairable: yes'
}

hci_cmd_succeeded() {
	tr '[:upper:]' '[:lower:]' <<< "$1" | grep -qE "${2}[[:space:]]+00"
}

legacy_le_advertising_enable() {
	local out

	timeout 5 bluetoothctl <<'EOF' 2>/dev/null || true
advertise off
quit
EOF
	sleep 0.5

	btmgmt -i hci0 le on 2>/dev/null || true
	hcitool -i hci0 cmd 0x08 0x000a 00 >/dev/null 2>&1 || true
	out=$(hcitool -i hci0 cmd 0x08 0x0006 80 00 80 00 03 00 00 00 00 00 00 00 00 07 00 2>&1) || true
	hci_cmd_succeeded "$out" "01 06 20" || return 1
	out=$(hcitool -i hci0 cmd 0x08 0x0008 \
		02 01 06 08 09 6c 75 62 61 6e 63 61 74 \
		00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 2>&1) || true
	hci_cmd_succeeded "$out" "01 08 20" || return 1
	out=$(hcitool -i hci0 cmd 0x08 0x0009 \
		02 01 06 08 09 6c 75 62 61 6e 63 61 74 \
		00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 2>&1) || true
	hci_cmd_succeeded "$out" "01 09 20" || true
	out=$(hcitool -i hci0 cmd 0x08 0x000a 01 2>&1) || true
	hci_cmd_succeeded "$out" "01 0a 20"
}

set_adapter_pairable() {
	local path
	btmgmt -i hci0 bondable on 2>/dev/null || true
	path=$(adapter_dbus_path)
	[ -n "$path" ] || return 1
	busctl set-property org.bluez "$path" org.bluez.Adapter1 Pairable b true \
		2>/dev/null || true
}

ensure_ble_advertising() {
	local i
	btmgmt -i hci0 le on 2>/dev/null || true
	btmgmt -i hci0 bondable on 2>/dev/null || true
	btmgmt -i hci0 discov yes 0 2>/dev/null || true
	for i in $(seq 1 2); do
		wait_for_bluetoothctl || sleep 1
		timeout 10 bluetoothctl <<'EOF' 2>/dev/null || true
power on
agent on
default-agent
pairable on
discoverable on
quit
EOF
		set_adapter_pairable
		sleep 0.5
		if legacy_le_advertising_enable && bt_pairable_yes; then
			return 0
		fi
		sleep 1
	done
	return 1
}

bt_full_reset

modprobe hci_uart 2>/dev/null || true
if ! lsmod | grep -q '^sprdbt_tty '; then
	modprobe sprdbt_tty 2>/dev/null || true
	if ! lsmod | grep -q '^sprdbt_tty '; then
		if [ -f "$MOD_DIR/sprdbt_tty.ko" ]; then
			insmod "$MOD_DIR/sprdbt_tty.ko" 2>/dev/null || true
		fi
	fi
fi
if ! lsmod | grep -q '^sprdbt_tty ' && [ ! -e /dev/ttyBT0 ]; then
	echo "ERROR: sprdbt_tty unavailable (module not loaded, /dev/ttyBT0 missing)"
	exit 1
fi

for _ in $(seq 1 120); do
	[ -e /dev/ttyBT0 ] && break
	sleep 1
done
[ -e /dev/ttyBT0 ] || exit 1

for name in /sys/class/rfkill/rfkill*/name; do
	[ -f "$name" ] || continue
	grep -q bluetooth "$name" && echo 0 > "$(dirname "$name")/soft"
done

wait_before_bt_attach

DMESG_MARK=$(dmesg 2>/dev/null | wc -l)

pkill -x hciattach 2>/dev/null || true
sleep 0.5
hciattach /dev/ttyBT0 any 1500000 flow
sleep 1

hciconfig hci0 up
wait_for_kernel_bt_init "$DMESG_MARK"

timeout 10 systemctl start bluetooth 2>/dev/null || true
sleep 1
wait_for_hci_mgmt || sleep 2

hciconfig hci0 class 0x000100
hciconfig hci0 name "$BT_NAME" 2>/dev/null || true
hciconfig hci0 piscan

btmgmt -i hci0 power on
btmgmt -i hci0 le on
btmgmt -i hci0 connectable on
btmgmt -i hci0 bondable on
btmgmt -i hci0 discov yes 0
btmgmt -i hci0 name "$BT_NAME"

ensure_ble_advertising || echo "WARN: legacy LE advertising setup failed"

echo "=== BT status ==="
hciconfig hci0 | grep -E 'BD Address|UP|ISCAN'
timeout 3 bluetoothctl show 2>/dev/null | grep -E 'Controller|Name|Discoverable|Pairable' || true
dmesg 2>/dev/null | grep -iE 'sprd:' | tail -5 || true
echo "OK: Bluetooth ready (${BT_NAME}, kernel calib + legacy HCI LE adv)"
