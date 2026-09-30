#!/bin/bash -e

# Directory contains the target rootfs
TARGET_ROOTFS_DIR="binary-noble"
CHROMIUM_EXPECTED_VERSION="132.0.6834.83+rk15"
CHROMIUM_DEB="packages/arm64/chromium/chromium-ozone-wayland_132.0.6834.83_arm64.deb"

if [ ! $SOC ]; then
    echo "---------------------------------------------------------"
    echo "please enter soc number:"
    echo "请输入要构建CPU的序号:"
    echo "[0] Exit Menu"
    echo "[1] rk3128"
    echo "[2] rk3562"
    echo "[3] rk3566/rk3568"
    echo "[4] rk3576"
    echo "[5] rk3588/rk3588s"
    echo "[6] rk3572"
    echo "---------------------------------------------------------"
    read input

    case $input in
        0)  exit ;;
        1)  SOC=rk3128 ;;
        2)  SOC=rk3562 ;;
        3)  SOC=rk356x ;;
        4)  SOC=rk3576 ;;
        5)  SOC=rk3588 ;;
        6)  SOC=rk3572 ;;
        *)  echo 'input soc number error, exit !'
            exit;;
    esac
    echo -e "\033[47;36m set SOC=$SOC...... \033[0m"
fi

if [ ! $TARGET ]; then
    echo "---------------------------------------------------------"
    echo "please enter TARGET version number:"
	echo "请输入要构建的根文件系统版本:"
	echo "[0] Exit Menu"
	echo "[1] kde (Wayland)"
	echo "[2] lite"
    echo "---------------------------------------------------------"
    read input

	case $input in
		0)  exit ;;
		1) TARGET=kde ;;
		2) TARGET=lite ;;
        *)  echo -e "\033[47;36m input TARGET version number error, exit ! \033[0m"
            exit;;
    esac
	echo -e "\033[47;36m set TARGET=$TARGET...... \033[0m"
fi

case "$TARGET" in
	kde|lite) ;;
	*) echo "Unsupported Ubuntu target: $TARGET (expected kde or lite)" >&2; exit 1 ;;
esac

install_packages() {
    case $SOC in
        rk3399|rk3399pro)
        MALI=midgard-t86x-r18p0
        ISP=rkisp
        ;;
        rk3328)
        MALI=utgard-450-r7p0
        ISP=rkisp
        ;;
        rk3326|px30)
        MALI=bifrost-g31-g24p0
        ISP=rkisp
        ;;
        rk3128|rk3036)
        MALI=utgard-400
        ISP=rkisp
        ;;
        rk3562)
        MALI=bifrost-g52-g24p0
        ISP=rkaiq_rk3562
        MIRROR=carp-rk356x
        ;;
        rk356x|rk3566|rk3568)
        MALI=bifrost-g52-g24p0
        ISP=rkaiq_rk3568
        MIRROR=carp-rk356x
        ;;
        rk3572)
        MALI=valhall-g310-g29p1
        ISP=rkaiq_rk3572
        ;;
        rk3576)
        MALI=bifrost-g52-g24p0
        ISP=rkaiq_rk3576
        ;;
        rk3588|rk3588s)
        MALI=valhall-g610-g24p0
        ISP=rkaiq_rk3588
        MIRROR=carp-rk3588
        ;;
        *)
        echo "Unsupported SoC: $SOC" >&2
        return 1
        ;;
    esac
}

verify_chromium_video_inputs() {
    [ "$TARGET" != lite ] || return 0
    [ "$ARCH" = arm64 ] || {
        echo "Chromium Ozone Wayland is only built for arm64" >&2
        return 1
    }

    [ -f "$CHROMIUM_DEB" ] || {
        echo "Missing Chromium package: $CHROMIUM_DEB" >&2
        return 1
    }
    local package_version
    package_version="$(dpkg-deb -f "$CHROMIUM_DEB" Version)"
    [ "$package_version" = "$CHROMIUM_EXPECTED_VERSION" ] || {
        echo "Expected Chromium $CHROMIUM_EXPECTED_VERSION, found $package_version" >&2
        return 1
    }

    (cd packages/arm64/chromium && sha256sum -c SHA256SUMS)
    test -x overlay/usr/local/sbin/setup-chromium-v4l2-rkmpp.sh
    test -x overlay/usr/local/sbin/verify-chromium-video-stack
    grep -F '/usr/local/sbin/setup-chromium-v4l2-rkmpp.sh' \
        overlay/etc/init.d/rockchip.sh >/dev/null
    grep -Eq '^[[:space:]]*alsa_monitor\.enabled[[:space:]]*=[[:space:]]*false[[:space:]]*$' \
        overlay/etc/wireplumber/main.lua.d/51-disable-alsa.lua
    if grep '^CHROME_EXTRA_ARGS=' overlay/usr/local/share/lubancat/chromium-wrapper | \
        grep -F -- '--use-cmd-decoder=passthrough' >/dev/null; then
        echo "Chromium wrapper must not enable passthrough command decoder" >&2
        return 1
    fi

    local package_glob
    local -a package_matches
    for package_glob in \
        'libv4l-0t64_*.deb' \
        'libv4lconvert0t64_*.deb' \
        'libv4l2rds0t64_*.deb' \
        'libv4l-rkmpp_*.deb' \
        'v4l-utils_*.deb'; do
        mapfile -t package_matches < <(
            compgen -G "packages/$ARCH/libv4l/$package_glob" || true
        )
        if [ "${#package_matches[@]}" -ne 1 ]; then
            echo "Expected exactly one libv4l package matching $package_glob, found ${#package_matches[@]}" >&2
            printf '  %s\n' "${package_matches[@]}" >&2
            return 1
        fi
        dpkg-deb --info "${package_matches[0]}" >/dev/null
    done
}

# Select the Bluetooth init service from the WiFi described by the boot DTB.
UWE_BT_SERVICE=false
BOARD_DTB="../kernel/arch/arm64/boot/dts/rockchip/${RK_KERNEL_DTS_NAME:-${SOC}-lubancat-generic}.dtb"
if [ -f "$BOARD_DTB" ] && command -v fdtget >/dev/null; then
    if [ "$(fdtget -t s "$BOARD_DTB" /sprd-wlan compatible 2>/dev/null || true)" = sprd,unisoc-wifi ] &&
       [ "$(fdtget -t s "$BOARD_DTB" /sprd-wlan status 2>/dev/null || true)" = okay ] &&
       [ "$(fdtget -t s "$BOARD_DTB" /uwe-bsp status 2>/dev/null || true)" = okay ]; then
        UWE_BT_SERVICE=true
    fi
else
    echo "UWE Bluetooth selection: DTB unavailable ($BOARD_DTB); service stays disabled" >&2
fi

case "${ARCH:-$1}" in
    arm|arm32|armhf)
        ARCH=armhf
        ;;
    *)
        ARCH=arm64
        ;;
esac

echo -e "\033[47;36m Building for $ARCH \033[0m"

if [ ! $VERSION ]; then
    VERSION="release"
fi

echo -e "\033[47;36m Building for $VERSION \033[0m"

# Fail before deleting an existing rootfs if any part of the validated
# Chromium/video/audio stack is missing or stale.
verify_chromium_video_inputs
if [ "${VERIFY_INPUTS_ONLY:-false}" = true ]; then
    echo "Chromium video stack input verification passed"
    exit 0
fi

if ! compgen -G "ubuntu-base-noble-$TARGET-$ARCH-*.tar.gz" >/dev/null; then
    echo "\033[41;36m Run mk-base-ubuntu.sh first \033[0m"
    exit -1
fi

finish() {
    sudo umount $TARGET_ROOTFS_DIR/dev
    exit -1
}
trap finish ERR

echo -e "\033[47;36m Extract image \033[0m"
sudo rm -rf $TARGET_ROOTFS_DIR
BASE_ARCHIVE=$(ls -1t ubuntu-base-noble-$TARGET-$ARCH-*.tar.gz | head -n1)
sudo tar -xpf "$BASE_ARCHIVE"
grep -q '^VERSION_CODENAME=noble$' "$TARGET_ROOTFS_DIR/etc/os-release" || {
    echo "Refusing a non-Noble base archive" >&2
    exit 1
}

# packages folder
sudo mkdir -p $TARGET_ROOTFS_DIR/packages
# Only board-specific packages enter the rootfs; distribution libraries come
# from Noble APT, never from historical binary caches.
for category in libmali rkaiq rkisp rga2 mpp gst-rkmpp libv4l rknpu2; do
    if [ -d "packages/$ARCH/$category" ]; then
        # Some SDK package categories are links outside this repository. Copy
        # their contents because those relative links cannot resolve in chroot.
        sudo cp -aL "packages/$ARCH/$category" "$TARGET_ROOTFS_DIR/packages/"
    fi
done
if [ "$TARGET" != lite ]; then
    [ "$ARCH" = arm64 ] || { echo "Chromium Ozone Wayland is only built for arm64" >&2; exit 1; }
    (cd packages/arm64/chromium && sha256sum -c SHA256SUMS)
    sudo cp -a "packages/$ARCH/chromium" "$TARGET_ROOTFS_DIR/packages/"
fi
# KDE needs the tested pinyin fixes even when using an old base tarball.
if [ "$TARGET" = kde ]; then
    [ "$ARCH" = arm64 ] || { echo "Patched Maliit is only built for arm64" >&2; exit 1; }
    (cd packages/arm64/maliit && sha256sum -c SHA256SUMS)
    sudo cp -a packages/arm64/maliit "$TARGET_ROOTFS_DIR/packages/"
fi
# Remove rktoolkit's duplicate modetest before it reaches the target's dpkg.
for package in packages/"$ARCH"/rktoolkit/*.deb; do
    sudo bash ./prepare-rktoolkit.sh "$package" \
        "$TARGET_ROOTFS_DIR/packages/rktoolkit/$(basename "$package")"
done
#GPU/CAMERA packages folder
install_packages
sudo mkdir -p $TARGET_ROOTFS_DIR/packages/install_packages
shopt -s nullglob
MALI_PACKAGES=("packages/$ARCH/libmali/libmali-$MALI-wayland-gbm_"*"_$ARCH.deb")
shopt -u nullglob
if [ "${#MALI_PACKAGES[@]}" -ne 1 ]; then
    echo "Expected exactly one Wayland libmali package for $SOC ($MALI), found ${#MALI_PACKAGES[@]}" >&2
    printf '  %s\n' "${MALI_PACKAGES[@]}" >&2
    exit 1
fi
sudo cp -rpfv "${MALI_PACKAGES[0]}" $TARGET_ROOTFS_DIR/packages/install_packages
sudo cp -rpfv packages/$ARCH/${ISP:0:5}/camera_engine_$ISP*.deb $TARGET_ROOTFS_DIR/packages/install_packages

#linux kernel deb
if compgen -G '../linux-headers*.deb' >/dev/null; then
    Image_Deb=$(basename "$(ls -1t ../linux-headers*.deb | head -n1)")
    sudo mkdir -p $TARGET_ROOTFS_DIR/boot/kerneldeb
    sudo touch $TARGET_ROOTFS_DIR/boot/build-host
    sudo cp -vrpf ../${Image_Deb} $TARGET_ROOTFS_DIR/boot/kerneldeb
    sudo cp -vrpf ../${Image_Deb/headers/image} $TARGET_ROOTFS_DIR/boot/kerneldeb
fi

# overlay folder
sudo cp -rpf overlay/* $TARGET_ROOTFS_DIR/

# overlay-firmware folder
sudo cp -rpf overlay-firmware/* $TARGET_ROOTFS_DIR/

# UWE5621 WiFi/BT firmware
for UWE_FW_SRC in ../kernel/firmware/uwe5621ds ../kernel-6.12/firmware/uwe5621ds; do
	if [ -d "$UWE_FW_SRC" ]; then
		echo -e "\033[47;36m Install UWE5621 firmware from $UWE_FW_SRC \033[0m"
		sudo mkdir -p $TARGET_ROOTFS_DIR/lib/firmware/uwe5621ds
		sudo cp -a "$UWE_FW_SRC"/. $TARGET_ROOTFS_DIR/lib/firmware/uwe5621ds/
		# sprdwl_ng looks up wifi_<chipid>_<n>ant.ini under /lib/firmware by default
		sudo ln -sf uwe5621ds/wifi_56630001_3ant.ini \
			$TARGET_ROOTFS_DIR/lib/firmware/wifi_56630001_3ant.ini
		break
	fi
done

# overlay-debug folder
# adb, video, camera  test file
if [ "$VERSION" == "debug" ]; then
    sudo cp -rpf overlay-debug/* $TARGET_ROOTFS_DIR/
fi

# Normalize sources even when reusing a base cache made by an older script.
sudo install -D -m 0644 ubuntu.sources "$TARGET_ROOTFS_DIR/etc/apt/sources.list.d/ubuntu.sources"
sudo rm -f "$TARGET_ROOTFS_DIR/etc/apt/sources.list"

## hack the serial
sudo cp -f overlay/usr/lib/systemd/system/serial-getty@.service $TARGET_ROOTFS_DIR/lib/systemd/system/serial-getty@.service

echo -e "\033[47;36m Change root.....................\033[0m"
if [ "$ARCH" == "armhf" ]; then
    sudo cp /usr/bin/qemu-arm-static $TARGET_ROOTFS_DIR/usr/bin/
elif [ "$ARCH" == "arm64"  ]; then
    sudo cp /usr/bin/qemu-aarch64-static $TARGET_ROOTFS_DIR/usr/bin/
fi

./ch-mount.sh -m $TARGET_ROOTFS_DIR

ID=$(stat --format %u $TARGET_ROOTFS_DIR)

sudo chroot $TARGET_ROOTFS_DIR/ /bin/bash -e << EOF

# Fixup owners
if [ "$ID" -ne 0 ]; then
    find / -user $ID -exec chown -h 0:0 {} \;
fi
for u in \$(ls /home/); do
    chown -h -R \$u:\$u /home/\$u
done

# Add embedfire packages source
mkdir -p /etc/apt/keyrings
curl -fsSL https://Embedfire.github.io/keyfile | gpg --dearmor -o /etc/apt/keyrings/embedfire.gpg
chmod a+r /etc/apt/keyrings/embedfire.gpg
echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/embedfire.gpg] https://cloud.embedfire.com/mirrors/ebf-debian carp-lbc main" | tee /etc/apt/sources.list.d/embedfire-lbc.list > /dev/null
if [ $MIRROR ]; then
    echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/embedfire.gpg] https://cloud.embedfire.com/mirrors/ebf-debian $MIRROR main" | tee /etc/apt/sources.list.d/embedfire-$MIRROR.list > /dev/null
fi

export LC_ALL=C.UTF-8
export DEBIAN_FRONTEND=noninteractive
# Target daemons must not run inside the build chroot.
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod +x /usr/sbin/policy-rc.d
printf '%s\n' 'Dpkg::Options { "--force-confdef"; "--force-confold"; };' > /etc/apt/apt.conf.d/99lubancat-build
apt-get update
apt-get -y -o APT::Get::Always-Include-Phased-Updates=true dist-upgrade

chmod o+x /usr/lib/dbus-1.0/dbus-daemon-launch-helper
# Ubuntu Base may not provide rc.local. Preserve any existing customization.
if [ ! -e /etc/rc.local ]; then
    printf '#!/bin/sh -e\n\nexit 0\n' > /etc/rc.local
fi
chmod +x /etc/rc.local

export DEBIAN_FRONTEND=noninteractive
# Keep overlay conffiles (e.g. /etc/bluetooth/main.conf); never read prompts from
# stdin here — this script is fed to chroot bash via heredoc.
printf '%s\n' \
	'Dpkg::Options {' \
	'   "--force-confdef";' \
	'   "--force-confold";' \
	'};' \
	> /etc/apt/apt.conf.d/99lubancat-build
export APT_INSTALL="apt-get install -fy --allow-downgrades -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

echo -e "\033[47;36m ---------- LubanCat -------- \033[0m"
apt purge initramfs-tools -y

\${APT_INSTALL} dialog toilet u-boot-tools edid-decode logrotate fire-config lbc-test fdisk
if [ "$TARGET" = kde ]; then
	    # Reconcile the full desktop even when reusing an older minimal base tarball.
	    /usr/local/sbin/install-kde-desktop
elif [ "$TARGET" == "lite" ]; then
	    \${APT_INSTALL} bluez bluez-tools
fi

\${APT_INSTALL} /packages/install_packages/*.deb

if [ "$TARGET" != lite ]; then
    echo -e "\033[47;36m ------- Install Chromium ----- \033[0m"
    \${APT_INSTALL} /packages/chromium/*.deb
    if [ -f /usr/local/share/lubancat/chromium-wrapper ]; then
        install -m 0755 /usr/local/share/lubancat/chromium-wrapper \
            /usr/lib/chromium/chromium-wrapper
    fi
    chromium --version
fi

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

if [ "$TARGET" = kde ]; then
	    echo -e "\033[47;36m ------ Setup Video---------- \033[0m"
    \${APT_INSTALL} gstreamer1.0-plugins-bad gstreamer1.0-plugins-base gstreamer1.0-plugins-ugly gstreamer1.0-tools gstreamer1.0-alsa \
    gstreamer1.0-plugins-base-apps

    \${APT_INSTALL} /packages/mpp/*
    \${APT_INSTALL} /packages/gst-rkmpp/*.deb
    \${APT_INSTALL} gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good
elif [ "$TARGET" == "lite" ]; then
    echo -e "\033[47;36m ------ Setup Video---------- \033[0m"
    \${APT_INSTALL} /packages/mpp/*
    \${APT_INSTALL} /packages/gst-rkmpp/*.deb
fi

if [ "$TARGET" = kde ]; then
	    echo -e "\033[47;36m ----- Install libv4l (patched) + libv4l-rkmpp ----- \033[0m"
	    \${APT_INSTALL} /packages/libv4l/libv4l-0t64_*.deb \
	        /packages/libv4l/libv4lconvert0t64_*.deb \
	        /packages/libv4l/libv4l2rds0t64_*.deb \
	        /packages/libv4l/libv4l-rkmpp_*.deb \
	        /packages/libv4l/v4l-utils_*.deb
fi

echo -e "\033[47;36m ------- Install libdrm ------ \033[0m"
\${APT_INSTALL} libdrm2 libdrm-common libdrm-tests

if [ -e "/usr/lib/aarch64-linux-gnu" ] ; then
echo -e "\033[47;36m ------- move rknpu2 --------- \033[0m"
mv /packages/rknpu2/rknpu2.tar  /
fi

echo -e "\033[47;36m ----- Install rktoolkit ----- \033[0m"
\${APT_INSTALL} /packages/rktoolkit/*.deb

apt-get check

# mark package to hold
# Keep distribution libraries upgradable; do not freeze all packages.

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
        if [ "$TARGET" = kde ] && [ "\$service" = bluetooth ]; then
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
# Preserve Noble Mesa DRI modules; libmali selects its own EGL/GBM via ldconfig.
if [ "$TARGET" == "kde" ]; then
    /usr/local/sbin/install-kde-desktop --check
    # Install after all APT upgrades, before QML diversions/configuration.
    (cd /packages/maliit && sha256sum -c SHA256SUMS)
    \${APT_INSTALL} /packages/maliit/maliit-keyboard_2.3.1-5build2+lubancat2_arm64.deb
    test "\$(dpkg-query -W -f='\${Version}' maliit-keyboard)" = 2.3.1-5build2+lubancat2
    /usr/local/sbin/configure-kde-wayland
fi

if [ "$TARGET" != lite ]; then
    EXPECTED_CHROMIUM_VERSION="$CHROMIUM_EXPECTED_VERSION" \
        /usr/local/sbin/verify-chromium-video-stack
fi

rm -f /usr/sbin/policy-rc.d
rm -rf /home/$(whoami)
rm -rf /var/lib/apt/lists/*
rm -rf /var/cache/
rm -rf /packages/
rm -rf /boot/*
rm -rf /root/.bash_history

EOF

./ch-mount.sh -u $TARGET_ROOTFS_DIR

source ./mk-image.sh 
