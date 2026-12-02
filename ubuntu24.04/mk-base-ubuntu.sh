#!/bin/bash -e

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
		0)  exit;;
		1)  TARGET=kde ;;
		2)  TARGET=lite ;;
		*)  echo -e "\033[47;36m input TARGET version number error, exit ! \033[0m"
			exit;;
	esac
	    echo -e "\033[47;36m set TARGET=$TARGET...... \033[0m"
fi

case "$TARGET" in
	kde|lite) ;;
	*) echo "Unsupported Ubuntu target: $TARGET (expected kde or lite)" >&2; exit 1 ;;
esac

if [ "$ARCH" == "armhf" ]; then
	ARCH='armhf'
elif [ "$ARCH" == "arm64" ]; then
	ARCH='arm64'
else
    ARCH="arm64"
    echo -e "\033[47;36m set default ARCH=arm64...... \033[0m"
fi

TARGET_ROOTFS_DIR="binary-noble"

sudo rm -rf $TARGET_ROOTFS_DIR/

if [ ! -d $TARGET_ROOTFS_DIR ] ; then
    sudo mkdir -p $TARGET_ROOTFS_DIR

    if [ ! -e ubuntu-base-24.04.5-base-$ARCH.tar.gz ]; then
        echo "\033[36m wget ubuntu-base-24.04.5-base-"$ARCH".tar.gz \033[0m"
        wget -c https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-$ARCH.tar.gz
    fi
    case "$ARCH" in
        arm64) BASE_SHA256=a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2 ;;
        armhf) BASE_SHA256=4fcee4d278f1c5232e085a021a85e4c6cef3853557a88d98ff380b5e5d5841bb ;;
    esac
    printf '%s  %s\n' "$BASE_SHA256" "ubuntu-base-24.04.5-base-$ARCH.tar.gz" | sha256sum -c -
    sudo tar -xzf ubuntu-base-24.04.5-base-$ARCH.tar.gz -C $TARGET_ROOTFS_DIR/
    sudo cp -b /etc/resolv.conf $TARGET_ROOTFS_DIR/etc/resolv.conf
    sudo install -D -m 0644 ubuntu.sources "$TARGET_ROOTFS_DIR/etc/apt/sources.list.d/ubuntu.sources"
    sudo rm -f "$TARGET_ROOTFS_DIR/etc/apt/sources.list"
    # Ubuntu Base has no CA bundle. Bootstrap HTTPS using the build host's
    # trust store; ca-certificates below installs the target's own bundle.
    if [ ! -s "$TARGET_ROOTFS_DIR/etc/ssl/certs/ca-certificates.crt" ]; then
        sudo install -D -m 0644 /etc/ssl/certs/ca-certificates.crt \
            "$TARGET_ROOTFS_DIR/etc/ssl/certs/ca-certificates.crt"
    fi

    if [ "$ARCH" == "armhf" ]; then
	    sudo cp -b /usr/bin/qemu-arm-static $TARGET_ROOTFS_DIR/usr/bin/
    elif [ "$ARCH" == "arm64"  ]; then
	    sudo cp -b /usr/bin/qemu-aarch64-static $TARGET_ROOTFS_DIR/usr/bin/
    fi
fi

finish() {
    ./ch-mount.sh -u $TARGET_ROOTFS_DIR
    echo -e "error exit"
    exit -1
}
trap finish ERR

if [ "$TARGET" = kde ]; then
    sudo install -D -m 0755 overlay/usr/local/sbin/install-kde-desktop \
        "$TARGET_ROOTFS_DIR/usr/local/sbin/install-kde-desktop"
    sudo install -D -m 0644 overlay/usr/local/share/baicai/kde-packages.list \
        "$TARGET_ROOTFS_DIR/usr/local/share/baicai/kde-packages.list"
fi

echo -e "\033[47;36m Change root.................... \033[0m"

./ch-mount.sh -m $TARGET_ROOTFS_DIR

sudo chroot $TARGET_ROOTFS_DIR/ /bin/bash -e << EOF

export DEBIAN_FRONTEND=noninteractive
export APT_INSTALL="apt-get install -fy --allow-downgrades"

export LC_ALL=C.UTF-8

# Do not start target services while constructing the image.
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod +x /usr/sbin/policy-rc.d
apt-get -y update
apt-get -y --no-install-recommends install ca-certificates
apt-get -y -o APT::Get::Always-Include-Phased-Updates=true dist-upgrade

if [ "$TARGET" == "kde" ]; then
	/usr/local/sbin/install-kde-desktop
elif [ "$TARGET" == "lite" ]; then
	    \${APT_INSTALL} rsyslog sudo dialog apt-utils ntp evtest acpid
fi

\${APT_INSTALL} net-tools openssh-server ifupdown alsa-utils network-manager gdb inetutils-ping libssl-dev \
    vsftpd tcpdump can-utils i2c-tools strace vim iperf3 ethtool netplan.io toilet htop pciutils usbutils curl \
    whiptail gnupg bc util-linux-extra xinput gdisk parted gcc sox libsox-fmt-all gpiod libgpiod-dev python3-pip python3-venv python3-libgpiod \
    guvcview u-boot-tools bash-completion

\${APT_INSTALL} ttf-wqy-zenhei xfonts-intl-chinese

# Mesa is the GPU userspace for Panfrost/Panthor (no proprietary libmali).
\${APT_INSTALL} libegl-mesa0 libgles2 libgbm1 libgl1-mesa-dri \
    mesa-vulkan-drivers mesa-utils libglx-mesa0

python3 -m venv --system-site-packages /opt/baicai-python
/opt/baicai-python/bin/pip install python-periphery Adafruit-Blinka -i https://mirrors.aliyun.com/pypi/simple/

HOST=baicai

# Create User
useradd -G sudo -m -s /bin/bash cat
passwd cat <<IEOF
temppwd
temppwd
IEOF
gpasswd -a cat video
gpasswd -a cat audio
gpasswd -a cat render
passwd root <<IEOF
root
root
IEOF

# allow root login
sed -i '/pam_securetty.so/s/^/# /g' /etc/pam.d/login

# hostname
echo baicai > /etc/hostname
printf "127.0.0.1 localhost\n127.0.1.1 baicai\n::1 localhost ip6-localhost ip6-loopback\n" > /etc/hosts

# set localtime
ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime

# workaround 90s delay
services=(NetworkManager systemd-networkd)
for service in \${services[@]}; do
  systemctl mask \${service}-wait-online.service
done

# disbale the wire/nl80211
systemctl mask wpa_supplicant-wired@
systemctl mask wpa_supplicant-nl80211@
systemctl mask wpa_supplicant@

# Make systemd less spammy

sed -i 's/#LogLevel=info/LogLevel=warning/' \
  /etc/systemd/system.conf

sed -i 's/#LogTarget=journal-or-kmsg/LogTarget=journal/' \
  /etc/systemd/system.conf

# Board development account: preserve the SDK's passwordless sudo policy.
printf '%%sudo ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/010-baicai
chmod 0440 /etc/sudoers.d/010-baicai
visudo -cf /etc/sudoers

rm -f /usr/sbin/policy-rc.d
apt-get clean
rm -rf /var/lib/apt/lists/*

sync

EOF

./ch-mount.sh -u $TARGET_ROOTFS_DIR

DATE=$(date +%Y%m%d)
echo -e "\033[47;36m Run tar pack ubuntu-base-noble-$TARGET-$ARCH-$DATE.tar.gz \033[0m"
sudo tar zcf ubuntu-base-noble-$TARGET-$ARCH-$DATE.tar.gz $TARGET_ROOTFS_DIR
