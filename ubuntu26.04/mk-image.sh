#!/bin/bash -e

TARGET_ROOTFS_DIR=./binary-resolute

if [ -n "${RK_ROOTFS_IMAGE:-}" ]; then
	ROOTFSIMAGE="$RK_ROOTFS_IMAGE"
else
	ROOTFSIMAGE="ubuntu-resolute-${SOC}-${TARGET}-rootfs.img"
fi

echo "Making rootfs!"

rm -f "${ROOTFSIMAGE}"

for script in ./post-build.sh; do
	[ -f "$script" ] || continue
	sudo -E "$script" "$(realpath "$TARGET_ROOTFS_DIR")"
done

sudo ./add-build-info.sh "${TARGET_ROOTFS_DIR}"

# Apparent size + maximum alignment (file_count * block_size) + maximum journal size
IMAGE_SIZE_MB=$(( $(sudo du --apparent-size -sm "${TARGET_ROOTFS_DIR}" | cut -f1) + \
	$(sudo find "${TARGET_ROOTFS_DIR}" | wc -l) * 4 / 1024 + 64 ))

# Extra 10%
IMAGE_SIZE_MB=$(( IMAGE_SIZE_MB * 110 / 100 ))

sudo mkfs.ext4 -d "${TARGET_ROOTFS_DIR}" "${ROOTFSIMAGE}" "${IMAGE_SIZE_MB}M"

echo "Rootfs Image: ${ROOTFSIMAGE}"
