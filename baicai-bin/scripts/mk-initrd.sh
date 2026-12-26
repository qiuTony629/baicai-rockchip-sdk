#!/usr/bin/env bash
# Rebuild baicai-bin initrd (U-Boot legacy uImage / gzip ramdisk) for the
# current kernel tree. Refreshes modules.* metadata, Mali firmware, and
# e2fsprogs (for newer ext4 features such as FEATURE_C12/orphan_file), then
# repacks with mkimage.
set -euo pipefail

SDK_DIR=$(cd "$(dirname "$0")/../.." && pwd)
KERNEL_DIR=${KERNEL_DIR:-"$SDK_DIR/kernel"}
ARCH=${ARCH:-arm64}
OUT_DIR=${OUT_DIR:-"$SDK_DIR/baicai-bin/initrd/$ARCH"}
FW_SRC=${FW_SRC:-"$SDK_DIR/ubuntu26.04/overlay-firmware/usr/lib/firmware"}
# Ubuntu rootfs tree used to refresh e2fsck/glibc (must provide e2fsprogs >= 1.47)
ROOTFS_SRC=${ROOTFS_SRC:-"$SDK_DIR/ubuntu26.04/binary-resolute"}
BASE_INITRD=${BASE_INITRD:-}

# Copy a file or symlink into dest dir, preserving relative symlink targets.
install_path() {
	local src=$1 dest_dir=$2
	local base
	base=$(basename "$src")
	mkdir -p "$dest_dir"
	rm -f "$dest_dir/$base"
	cp -a "$src" "$dest_dir/$base"
}

# Refresh e2fsprogs (+ glibc) so initramfs fsck understands modern ext4 features.
# Resolute e2fsck needs newer glibc; older initrd libc only went to 2.35.
refresh_e2fsprogs() {
	local root=$1 src=$2
	local libdir="$src/usr/lib/aarch64-linux-gnu"
	local sbindir="$src/usr/sbin"
	local dest_lib="$root/usr/lib/aarch64-linux-gnu"
	local dest_sbin="$root/usr/sbin"

	if [ ! -x "$sbindir/e2fsck" ] || [ ! -e "$libdir/libext2fs.so.2" ]; then
		echo "[mk-initrd] skip e2fsprogs refresh (missing $sbindir/e2fsck)" >&2
		return 0
	fi

	echo "[mk-initrd] refreshing e2fsprogs from $src"

	mkdir -p "$dest_lib" "$dest_sbin"

	# Shared libraries required by e2fsck 1.47+ (and matching glibc)
	local lib
	for lib in \
		ld-linux-aarch64.so.1 \
		libc.so.6 \
		libext2fs.so.2 libext2fs.so.2.4 \
		libe2p.so.2 libe2p.so.2.3 \
		libcom_err.so.2 libcom_err.so.2.1 \
		libuuid.so.1 libuuid.so.1.3.0 \
		libblkid.so.1 libblkid.so.1.1.0
	do
		[ -e "$libdir/$lib" ] || {
			echo "[mk-initrd] missing $libdir/$lib" >&2
			exit 1
		}
		install_path "$libdir/$lib" "$dest_lib"
	done

	# Binaries (merged /usr: sbin -> usr/sbin)
	local bin
	for bin in e2fsck dumpe2fs logsave blkid; do
		[ -e "$sbindir/$bin" ] || continue
		install_path "$sbindir/$bin" "$dest_sbin"
	done
	# Keep fsck.ext* pointing at the refreshed e2fsck
	ln -sfn e2fsck "$dest_sbin/fsck.ext2"
	ln -sfn e2fsck "$dest_sbin/fsck.ext3"
	ln -sfn e2fsck "$dest_sbin/fsck.ext4"

	# Best-effort version stamp for logs
	if command -v qemu-aarch64-static >/dev/null; then
		qemu-aarch64-static -L "$root" "$dest_sbin/e2fsck" -V 2>&1 | head -1 \
			| sed 's/^/[mk-initrd] /' || true
	else
		strings "$dest_sbin/e2fsck" | grep -E '^e2fsck [0-9]' | head -1 \
			| sed 's/^/[mk-initrd] /' || true
	fi
}

KERNEL_VER=$(make -s -C "$KERNEL_DIR" kernelversion)
MAIN_VER=$(printf '%s' "$KERNEL_VER" | cut -d. -f1,2)
if [ -z "$BASE_INITRD" ]; then
	if [ -e "$OUT_DIR/initrd-$MAIN_VER" ]; then
		BASE_INITRD=$(readlink -f "$OUT_DIR/initrd-$MAIN_VER")
	elif [ -f "$OUT_DIR/initrd-$KERNEL_VER" ]; then
		BASE_INITRD="$OUT_DIR/initrd-$KERNEL_VER"
	else
		echo "No base initrd found under $OUT_DIR" >&2
		exit 1
	fi
fi

command -v mkimage >/dev/null || { echo "mkimage not found" >&2; exit 1; }
[ -f "$KERNEL_DIR/modules.builtin" ] || {
	echo "Missing $KERNEL_DIR/modules.builtin (build the kernel first)" >&2
	exit 1
}

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT
ROOT="$WORKDIR/root"
mkdir -p "$ROOT"

echo "[mk-initrd] base=$BASE_INITRD"
# --no-preserve-owner: allow rebuild as non-root / in constrained envs
dd if="$BASE_INITRD" bs=64 skip=1 status=none | gunzip | (
	cd "$ROOT" && cpio -idm --quiet --no-preserve-owner
)

MOD_DIR="$ROOT/lib/modules/$KERNEL_VER"
mkdir -p "$MOD_DIR"
# Drop stale module trees from other versions
find "$ROOT/lib/modules" -mindepth 1 -maxdepth 1 ! -name "$KERNEL_VER" -exec rm -rf {} +

# Refresh metadata from the built kernel (no .ko needed when drivers are builtin)
install -m 0644 "$KERNEL_DIR/modules.builtin" "$MOD_DIR/modules.builtin"
[ -f "$KERNEL_DIR/modules.order" ] && install -m 0644 "$KERNEL_DIR/modules.order" "$MOD_DIR/modules.order"
touch "$MOD_DIR/modules.dep" "$MOD_DIR/modules.alias" \
	"$MOD_DIR/modules.devname" "$MOD_DIR/modules.softdep" \
	"$MOD_DIR/modules.symbols"
if command -v depmod >/dev/null; then
	depmod -b "$ROOT" "$KERNEL_VER" 2>/dev/null || true
fi

# Sync firmware used early by builtin drivers (e.g. panthor, rtl_bt UART BT)
if [ -d "$FW_SRC" ]; then
	mkdir -p "$ROOT/usr/lib/firmware" "$ROOT/lib/firmware"
	for fw_sub in arm/mali rtl_bt; do
		if [ -d "$FW_SRC/$fw_sub" ]; then
			fw_parent=$(dirname "$fw_sub")
			rm -rf "$ROOT/usr/lib/firmware/$fw_sub"
			mkdir -p "$ROOT/usr/lib/firmware/$fw_parent"
			cp -a --no-preserve=ownership "$FW_SRC/$fw_sub" "$ROOT/usr/lib/firmware/$fw_parent/"
			# Keep legacy lib/firmware symlink tree consistent if present
			if [ -L "$ROOT/lib" ] || [ -d "$ROOT/lib/firmware" ]; then
				mkdir -p "$ROOT/lib/firmware/$fw_parent"
				rm -rf "$ROOT/lib/firmware/$fw_sub"
				cp -a --no-preserve=ownership "$FW_SRC/$fw_sub" "$ROOT/lib/firmware/$fw_parent/" 2>/dev/null || true
			fi
		fi
	done
fi

# Upgrade e2fsck so rootfs with orphan_file / FEATURE_C12 can be checked
if [ -d "$ROOTFS_SRC" ]; then
	refresh_e2fsprogs "$ROOT" "$ROOTFS_SRC"
else
	echo "[mk-initrd] WARN: ROOTFS_SRC missing ($ROOTFS_SRC); e2fsprogs not refreshed" >&2
fi

OUT_FILE="$OUT_DIR/initrd-$KERNEL_VER"
CPIO_GZ="$WORKDIR/initrd.cpio.gz"
(
	cd "$ROOT"
	find . | cpio -H newc -o --quiet | gzip -9
) >"$CPIO_GZ"

mkdir -p "$OUT_DIR"
mkimage -A "$ARCH" -O linux -T ramdisk -C gzip -n "baicai-initrd-$KERNEL_VER" \
	-d "$CPIO_GZ" "$OUT_FILE" >/dev/null
ln -sfn "initrd-$KERNEL_VER" "$OUT_DIR/initrd-$MAIN_VER"

echo "[mk-initrd] wrote $OUT_FILE"
echo "[mk-initrd] linked $OUT_DIR/initrd-$MAIN_VER -> initrd-$KERNEL_VER"
file "$OUT_FILE"
ls -lh "$OUT_FILE" "$OUT_DIR/initrd-$MAIN_VER"
