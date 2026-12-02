#!/bin/bash -e

### BEGIN INIT INFO
# Provides:          baicai
# Required-Start:
# Required-Stop:
# Default-Start:
# Default-Stop:
# Short-Description:
# Description:       First-boot DTB selection for Baicai boards (one per SoC).
### END INIT INFO

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

board_info() {
	SOC_type=$(tr '\0' '\n' < /proc/device-tree/compatible | sed -n 's/^rockchip,//p' | head -n1)
	echo "SOC_type:$SOC_type"

	case "$SOC_type" in
		rk3562)
			BOARD_NAME='Baicai RK3562'
			BOARD_DTB='rk3562-baicai.dtb'
			;;
		rk3566)
			BOARD_NAME='Baicai RK3566'
			BOARD_DTB='rk3566-baicai.dtb'
			;;
		rk3568)
			BOARD_NAME='Baicai RK3568'
			BOARD_DTB='rk3568-baicai.dtb'
			;;
		rk3572)
			BOARD_NAME='Baicai RK3572'
			BOARD_DTB='rk3572-baicai.dtb'
			;;
		rk3576)
			BOARD_NAME='Baicai RK3576'
			BOARD_DTB='rk3576-baicai.dtb'
			;;
		rk3588|rk3588s)
			BOARD_NAME='Baicai RK3588'
			BOARD_DTB='rk3588-baicai.dtb'
			;;
		*)
			echo "Unsupported SoC compatible: $SOC_type"
			BOARD_NAME='Baicai'
			BOARD_DTB=''
			;;
	esac

	BOARD_uEnv='uEnv.txt'
	echo "BOARD_NAME:$BOARD_NAME"
	echo "BOARD_DTB:$BOARD_DTB"
	echo "BOARD_uEnv:$BOARD_uEnv"
}

board_info

until [ -e "/dev/disk/by-partlabel/boot" ]
do
	echo "wait /dev/disk/by-partlabel/boot"
	sleep 0.1
done

if [ ! -e "/boot/boot_init" ] ; then
	if [ ! -e "/dev/disk/by-partlabel/userdata" ] ; then
		if [ ! -L "/boot/rk-kernel.dtb" ] ; then
			for x in $(cat /proc/cmdline); do
				case $x in
				root=*)
					Root_Part=${x#root=}
					;;
				boot_part=*)
					Boot_Part_Num=${x#boot_part=}
					;;
				esac
			done

			Boot_Part="${Root_Part::-1}${Boot_Part_Num}"
			mount "$Boot_Part" /boot
			echo "$Boot_Part  /boot  auto  defaults  0 2" >> /etc/fstab
		fi

		service lightdm stop || echo "skip error"

		apt install -fy --allow-downgrades /boot/kerneldeb/* || true
		apt-mark hold linux-headers-$(uname -r) linux-image-$(uname -r) || true

		if [ ! -s /boot/rockchip-board ] && [ -n "$BOARD_DTB" ]; then
			ln -sf "dtb/$BOARD_DTB" /boot/rk-kernel.dtb
			if [ -e "/boot/uEnv/$BOARD_uEnv" ]; then
				ln -sf "$BOARD_uEnv" /boot/uEnv/uEnv.txt
			fi
		fi

		touch /boot/boot_init
		rm -f /boot/kerneldeb/*
		cp -f /boot/logo_kernel.bmp /boot/logo.bmp 2>/dev/null || true
		reboot
	else
		echo "PARTLABEL=oem  /oem  ext2  defaults  0 2" >> /etc/fstab
		echo "PARTLABEL=userdata  /userdata  ext2  defaults  0 2" >> /etc/fstab
		touch /boot/boot_init
	fi
fi
