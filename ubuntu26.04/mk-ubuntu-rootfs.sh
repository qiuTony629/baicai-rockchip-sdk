#!/bin/bash -e

UBUNTU_CODENAME="resolute"
TARGET_ROOTFS_DIR="binary-${UBUNTU_CODENAME}"

# Normalize chip-family names from the SDK (e.g. rk3566_rk3568 -> rk356x).
case "${SOC:-}" in
	rk3566_rk3568) SOC=rk356x ;;
	rk3588s) SOC=rk3588 ;;
esac

if [ -z "${SOC:-}" ]; then
	echo "---------------------------------------------------------"
	echo "please enter soc number:"
	echo "请输入要构建CPU的序号:"
	echo "[0] Exit Menu"
	echo "[1] rk3562"
	echo "[2] rk3566/rk3568"
	echo "[3] rk3572"
	echo "[4] rk3576"
	echo "[5] rk3588/rk3588s"
	echo "---------------------------------------------------------"
	read -r input

	case "$input" in
		0)  exit 0 ;;
		1)  SOC=rk3562 ;;
		2)  SOC=rk356x ;;
		3)  SOC=rk3572 ;;
		4)  SOC=rk3576 ;;
		5)  SOC=rk3588 ;;
		*)  echo 'input soc number error, exit !'
			exit 1 ;;
	esac
	echo -e "\033[47;36m set SOC=$SOC...... \033[0m"
fi

if [ -z "${TARGET:-}" ]; then
	echo "---------------------------------------------------------"
	echo "please enter TARGET version number:"
	echo "请输入要构建的根文件系统版本:"
	echo "[0] Exit Menu"
	echo "[1] kde (Wayland)"
	echo "[2] lite"
	echo "---------------------------------------------------------"
	read -r input

	case "$input" in
		0)  exit 0 ;;
		1)  TARGET=kde ;;
		2)  TARGET=lite ;;
		*)  echo -e "\033[47;36m input TARGET version number error, exit ! \033[0m"
			exit 1 ;;
	esac
	echo -e "\033[47;36m set TARGET=$TARGET...... \033[0m"
fi

case "$TARGET" in
	kde|lite) ;;
	*) echo "Unsupported Ubuntu target: $TARGET (expected kde or lite)" >&2; exit 1 ;;
esac

# Map SoC -> Rockchip camera engine package stem. GPU userspace is Mesa
# (Panfrost/Panthor); proprietary libmali is not installed.
select_camera_isp() {
	case "$SOC" in
		rk3562)
			ISP=rkaiq_rk3562
			;;
		rk356x|rk3566|rk3568)
			ISP=rkaiq_rk3568
			;;
		rk3572)
			ISP=rkaiq_rk3572
			;;
		rk3576)
			ISP=rkaiq_rk3576
			;;
		rk3588|rk3588s)
			ISP=rkaiq_rk3588
			;;
		*)
			echo "Unsupported SoC: $SOC" >&2
			return 1
			;;
	esac
}

verify_kde_inputs() {
	[ "$TARGET" != lite ] || return 0

	grep -Eq '^[[:space:]]*monitor\.alsa[[:space:]]*=[[:space:]]*disabled[[:space:]]*$' \
		overlay/etc/wireplumber/wireplumber.conf.d/51-disable-alsa.conf
	grep -qx 'plasma-keyboard' overlay/usr/local/share/baicai/kde-packages.list
}

# Select the Bluetooth init service from the WiFi described by the boot DTB.
UWE_BT_SERVICE=false
BOARD_DTB="../kernel/arch/arm64/boot/dts/rockchip/${RK_KERNEL_DTS_NAME:-${SOC}-baicai}.dtb"
if [ -f "$BOARD_DTB" ] && command -v fdtget >/dev/null; then
	if [ "$(fdtget -t s "$BOARD_DTB" /sprd-wlan compatible 2>/dev/null || true)" = sprd,unisoc-wifi ] &&
	   [ "$(fdtget -t s "$BOARD_DTB" /sprd-wlan status 2>/dev/null || true)" = okay ] &&
	   [ "$(fdtget -t s "$BOARD_DTB" /uwe-bsp status 2>/dev/null || true)" = okay ]; then
		UWE_BT_SERVICE=true
	fi
else
	echo "UWE Bluetooth selection: DTB unavailable ($BOARD_DTB); service stays disabled" >&2
fi

case "${ARCH:-${1:-}}" in
	arm|arm32|armhf)
		ARCH=armhf
		;;
	*)
		ARCH=arm64
		;;
esac

echo -e "\033[47;36m Building for $ARCH \033[0m"

VERSION="${VERSION:-release}"
echo -e "\033[47;36m Building for $VERSION \033[0m"

# Fail before deleting an existing rootfs if required KDE overlay inputs are missing.
verify_kde_inputs
if [ "${VERIFY_INPUTS_ONLY:-false}" = true ]; then
	echo "KDE input verification passed"
	exit 0
fi

if ! compgen -G "ubuntu-base-${UBUNTU_CODENAME}-${TARGET}-${ARCH}-*.tar.gz" >/dev/null; then
	echo -e "\033[41;36m Run mk-base-ubuntu.sh first \033[0m"
	exit 1
fi

finish() {
	./ch-mount.sh -u "$TARGET_ROOTFS_DIR" || true
	exit 1
}
trap finish ERR

echo -e "\033[47;36m Extract image \033[0m"
sudo rm -rf "$TARGET_ROOTFS_DIR"
BASE_ARCHIVE=$(ls -1t "ubuntu-base-${UBUNTU_CODENAME}-${TARGET}-${ARCH}-"*.tar.gz | head -n1)
sudo tar -xpf "$BASE_ARCHIVE"
grep -q "^VERSION_CODENAME=${UBUNTU_CODENAME}$" "$TARGET_ROOTFS_DIR/etc/os-release" || {
	echo "Refusing a non-${UBUNTU_CODENAME} base archive" >&2
	exit 1
}

# packages folder
sudo mkdir -p "$TARGET_ROOTFS_DIR/packages"
# Only board-specific Rockchip packages enter the rootfs; Mesa GPU libs come
# from Resolute APT (see mk-base-ubuntu.sh). Proprietary libmali is not shipped.
for category in rkaiq rkisp rga2 mpp gst-rkmpp rknpu2; do
	if [ -d "packages/$ARCH/$category" ]; then
		sudo cp -aL "packages/$ARCH/$category" "$TARGET_ROOTFS_DIR/packages/"
	fi
done

# Remove rktoolkit's duplicate modetest before it reaches the target's dpkg.
for package in packages/"$ARCH"/rktoolkit/*.deb; do
	sudo bash ./prepare-rktoolkit.sh "$package" \
		"$TARGET_ROOTFS_DIR/packages/rktoolkit/$(basename "$package")"
done

# Camera engine (rkaiq/rkisp) — SoC-specific
select_camera_isp
sudo mkdir -p "$TARGET_ROOTFS_DIR/packages/install_packages"
sudo cp -rpfv "packages/$ARCH/${ISP:0:5}/camera_engine_${ISP}"*.deb \
	"$TARGET_ROOTFS_DIR/packages/install_packages/"

# Linux kernel debs
if compgen -G '../linux-headers*.deb' >/dev/null; then
	Image_Deb=$(basename "$(ls -1t ../linux-headers*.deb | head -n1)")
	sudo mkdir -p "$TARGET_ROOTFS_DIR/boot/kerneldeb"
	sudo touch "$TARGET_ROOTFS_DIR/boot/build-host"
	sudo cp -vrpf "../${Image_Deb}" "$TARGET_ROOTFS_DIR/boot/kerneldeb/"
	sudo cp -vrpf "../${Image_Deb/headers/image}" "$TARGET_ROOTFS_DIR/boot/kerneldeb/"
fi

# overlay folder (never preserve host UID/GID such as 1000 -> cat)
sudo cp -rf --no-preserve=ownership overlay/* "$TARGET_ROOTFS_DIR/"

# overlay-firmware folder
sudo cp -rf --no-preserve=ownership overlay-firmware/* "$TARGET_ROOTFS_DIR/"

# UWE5621 WiFi/BT firmware
for UWE_FW_SRC in ../kernel/firmware/uwe5621ds ../kernel-6.12/firmware/uwe5621ds; do
	if [ -d "$UWE_FW_SRC" ]; then
		echo -e "\033[47;36m Install UWE5621 firmware from $UWE_FW_SRC \033[0m"
		sudo mkdir -p "$TARGET_ROOTFS_DIR/lib/firmware/uwe5621ds"
		sudo cp -rf --no-preserve=ownership "$UWE_FW_SRC"/. "$TARGET_ROOTFS_DIR/lib/firmware/uwe5621ds/"
		# sprdwl_ng looks up wifi_<chipid>_<n>ant.ini under /lib/firmware by default
		sudo ln -sf uwe5621ds/wifi_56630001_3ant.ini \
			"$TARGET_ROOTFS_DIR/lib/firmware/wifi_56630001_3ant.ini"
		break
	fi
done

# overlay-debug folder (adb, video, camera test files)
if [ "$VERSION" = "debug" ]; then
	sudo cp -rf --no-preserve=ownership overlay-debug/* "$TARGET_ROOTFS_DIR/"
fi

# Normalize sources even when reusing a base cache made by an older script.
sudo install -D -m 0644 ubuntu.sources "$TARGET_ROOTFS_DIR/etc/apt/sources.list.d/ubuntu.sources"
sudo rm -f "$TARGET_ROOTFS_DIR/etc/apt/sources.list"

# Hack the serial
sudo cp -f overlay/usr/lib/systemd/system/serial-getty@.service \
	"$TARGET_ROOTFS_DIR/lib/systemd/system/serial-getty@.service"

echo -e "\033[47;36m Change root.....................\033[0m"
if [ "$ARCH" = "armhf" ]; then
	sudo cp /usr/bin/qemu-arm-static "$TARGET_ROOTFS_DIR/usr/bin/"
elif [ "$ARCH" = "arm64" ]; then
	sudo cp /usr/bin/qemu-aarch64-static "$TARGET_ROOTFS_DIR/usr/bin/"
fi

./ch-mount.sh -m "$TARGET_ROOTFS_DIR"

ID=$(stat --format %u "$TARGET_ROOTFS_DIR")

sudo chroot "$TARGET_ROOTFS_DIR/" /bin/bash -e << EOF

# Fixup owners: ensure system directories outside /home are root-owned and not group-writable.
if [ "$ID" -ne 0 ]; then
	find / -user $ID -exec chown -h 0:0 {} \;
fi
find /etc /usr -user 1000 -exec chown -h 0:0 {} + 2>/dev/null || true
chmod 0755 / /etc /usr /usr/share /usr/lib /usr/local 2>/dev/null || true
[ -d /etc/bluetooth ] && chown -R 0:0 /etc/bluetooth && chmod 0555 /etc/bluetooth
[ -f /etc/bluetooth/main.conf ] && chmod 0644 /etc/bluetooth/main.conf
for u in \$(ls /home/); do
	chown -h -R \$u:\$u /home/\$u
done

# Drop leftover LubanCat/EmbedFire APT sources from older base caches.
rm -f /etc/apt/sources.list.d/embedfire-*.list
rm -f /etc/apt/keyrings/embedfire.gpg

export LC_ALL=C.UTF-8
export DEBIAN_FRONTEND=noninteractive
# Target daemons must not run inside the build chroot.
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod +x /usr/sbin/policy-rc.d

# Keep overlay conffiles (e.g. /etc/bluetooth/main.conf); never read prompts from
# stdin here — this script is fed to chroot bash via heredoc.
printf '%s\n' \
	'Dpkg::Options {' \
	'   "--force-confdef";' \
	'   "--force-confold";' \
	'};' \
	> /etc/apt/apt.conf.d/99baicai-build
rm -f /etc/apt/apt.conf.d/99lubancat-build
export APT_INSTALL="apt-get install -fy --allow-downgrades -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

apt-get update
apt-get -y -o APT::Get::Always-Include-Phased-Updates=true dist-upgrade

chmod o+x /usr/lib/dbus-1.0/dbus-daemon-launch-helper
# Ubuntu Base may not provide rc.local. Preserve any existing customization.
if [ ! -e /etc/rc.local ]; then
	printf '#!/bin/sh -e\n\nexit 0\n' > /etc/rc.local
fi
chmod +x /etc/rc.local

echo -e "\033[47;36m ---------- Baicai -------- \033[0m"
apt-get purge initramfs-tools -y
# Remove LubanCat private packages if an old base cache still has them.
apt-get -y purge fire-config lbc-test 2>/dev/null || true

\${APT_INSTALL} dialog toilet u-boot-tools edid-decode logrotate fdisk
if [ "$TARGET" = "kde" ]; then
	# Reconcile the full desktop even when reusing an older minimal base tarball.
	/usr/local/sbin/install-kde-desktop
elif [ "$TARGET" = "lite" ]; then
	\${APT_INSTALL} bluez bluez-tools
fi

\${APT_INSTALL} /packages/install_packages/*.deb
\${APT_INSTALL} /boot/kerneldeb/* || true

echo -e "\033[47;36m ----- power management ----- \033[0m"
\${APT_INSTALL} pm-utils triggerhappy bsdmainutils
# Keep the packaged service unless the board overlay supplies an override.
if [ -f /etc/Powermanager/triggerhappy.service ]; then
	cp /etc/Powermanager/triggerhappy.service /lib/systemd/system/triggerhappy.service
fi
sed -i "s/#HandlePowerKey=.*/HandlePowerKey=ignore/" /etc/systemd/logind.conf

echo -e "\033[47;36m ----------- RGA  ----------- \033[0m"
\${APT_INSTALL} /packages/rga2/*.deb

echo -e "\033[47;36m ------ Setup Video---------- \033[0m"
if [ "$TARGET" = "kde" ]; then
	\${APT_INSTALL} gstreamer1.0-plugins-bad gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
		gstreamer1.0-plugins-ugly gstreamer1.0-tools gstreamer1.0-alsa gstreamer1.0-plugins-base-apps
fi
\${APT_INSTALL} /packages/mpp/*
\${APT_INSTALL} /packages/gst-rkmpp/*.deb

echo -e "\033[47;36m ------- Install libdrm ------ \033[0m"
\${APT_INSTALL} libdrm2 libdrm-common libdrm-tests

if [ -e "/usr/lib/aarch64-linux-gnu" ]; then
	echo -e "\033[47;36m ------- move rknpu2 --------- \033[0m"
	mv /packages/rknpu2/rknpu2.tar /
fi

echo -e "\033[47;36m ----- Install rktoolkit ----- \033[0m"
\${APT_INSTALL} /packages/rktoolkit/*.deb

apt-get check

echo -e "\033[47;36m ------- Custom Script ------- \033[0m"
systemctl mask systemd-networkd-wait-online.service
systemctl mask NetworkManager-wait-online.service
rm -f /lib/systemd/system/wpa_supplicant@.service
# Other desktop bases may omit these services; KDE needs BlueZ for its UI.
for service in hostapd bluetooth; do
	if [ -e /etc/systemd/system/\$service.service ] || \
	   [ -e /lib/systemd/system/\$service.service ] || \
	   [ -e /usr/lib/systemd/system/\$service.service ] || \
	   [ -e /etc/init.d/\$service ]; then
		if [ "$TARGET" = "kde" ] && [ "\$service" = "bluetooth" ]; then
			systemctl enable \$service.service
		else
			systemctl disable \$service.service
		fi
	fi
done
systemctl enable resize-all.service rockchip.service async.service usbdevice.service
if [ "$UWE_BT_SERVICE" = true ]; then
	systemctl enable uwe5621-bt.service
else
	systemctl disable uwe5621-bt.service
fi

echo -e "\033[47;36m  ---------- Clean ----------- \033[0m"
# Mesa (Panfrost/Panthor) is the GPU stack; keep Resolute DRI modules.
if [ "$TARGET" = "kde" ]; then
	/usr/local/sbin/install-kde-desktop --check
	/usr/local/sbin/configure-kde-wayland
fi

rm -f /usr/sbin/policy-rc.d
rm -rf /home/$(whoami)
rm -rf /var/lib/apt/lists/*
rm -rf /var/cache/
rm -rf /packages/
rm -rf /boot/*
rm -rf /root/.bash_history

EOF

./ch-mount.sh -u "$TARGET_ROOTFS_DIR"

# Re-apply after chroot: apt dist-upgrade may replace /lib/firmware and drop
# Panthor CSF blobs that are not in Ubuntu's linux-firmware package.
# RK3572 (Mali-G310 / GPU id 0xacb4) needs arm/mali/arch10.12/mali_csffw.bin.
echo -e "\033[47;36m Re-apply overlay-firmware (mali_csffw for Panthor) \033[0m"
sudo cp -rf --no-preserve=ownership overlay-firmware/* "$TARGET_ROOTFS_DIR/"
test -f "$TARGET_ROOTFS_DIR/usr/lib/firmware/arm/mali/arch10.12/mali_csffw.bin"

source ./mk-image.sh
