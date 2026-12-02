#!/usr/bin/env bash
# Rebuild baicai-bin initrd (U-Boot legacy uImage / gzip ramdisk) for the
# current kernel tree. Refreshes modules.* metadata and Mali firmware, then
# repacks with mkimage.
set -euo pipefail

SDK_DIR=$(cd "$(dirname "$0")/../.." && pwd)
KERNEL_DIR=${KERNEL_DIR:-"$SDK_DIR/kernel"}
ARCH=${ARCH:-arm64}
OUT_DIR=${OUT_DIR:-"$SDK_DIR/baicai-bin/initrd/$ARCH"}
FW_SRC=${FW_SRC:-"$SDK_DIR/ubuntu24.04/overlay-firmware/usr/lib/firmware"}
BASE_INITRD=${BASE_INITRD:-}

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

# Sync firmware used early by builtin drivers (e.g. panthor)
if [ -d "$FW_SRC" ]; then
	mkdir -p "$ROOT/usr/lib/firmware" "$ROOT/lib/firmware"
	if [ -d "$FW_SRC/arm/mali" ]; then
		rm -rf "$ROOT/usr/lib/firmware/arm/mali"
		mkdir -p "$ROOT/usr/lib/firmware/arm"
		cp -a "$FW_SRC/arm/mali" "$ROOT/usr/lib/firmware/arm/"
		# Keep legacy lib/firmware symlink tree consistent if present
		if [ -L "$ROOT/lib" ] || [ -d "$ROOT/lib/firmware" ]; then
			mkdir -p "$ROOT/lib/firmware/arm"
			rm -rf "$ROOT/lib/firmware/arm/mali"
			cp -a "$FW_SRC/arm/mali" "$ROOT/lib/firmware/arm/" 2>/dev/null || true
		fi
	fi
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
