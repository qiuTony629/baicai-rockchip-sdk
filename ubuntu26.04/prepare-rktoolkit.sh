#!/bin/bash
set -euo pipefail

# Prepare a build-local package; leave the SDK's original archive untouched.
if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <rktoolkit.deb> <output.deb>" >&2
    exit 2
fi

SOURCE_DEB=$(realpath "$1")
OUTPUT_DEB=$(realpath -m "$2")
if [ "$SOURCE_DEB" = "$OUTPUT_DEB" ]; then
    echo "The output must differ from the original package" >&2
    exit 1
fi
if [ "$(dpkg-deb -f "$SOURCE_DEB" Package)" != rktoolkit ]; then
    echo "Expected an rktoolkit package: $SOURCE_DEB" >&2
    exit 1
fi

mkdir -p "$(dirname "$OUTPUT_DEB")"
PACKAGE_DIR=$(mktemp -d "$(dirname "$OUTPUT_DEB")/.rktoolkit.XXXXXX")
trap 'rm -rf "$PACKAGE_DIR"' EXIT
dpkg-deb -R "$SOURCE_DEB" "$PACKAGE_DIR"

# Resolute's libdrm-tests owns modetest and supplies the matching DRM tool.
rm -f "$PACKAGE_DIR/usr/bin/modetest"
sed -i '/^Version:/s/$/+baicai1/' "$PACKAGE_DIR/DEBIAN/control"

# The legacy archive's md5sums also references files absent from its payload.
(
    cd "$PACKAGE_DIR"
    find . -path ./DEBIAN -prune -o -type f -print0 |
        LC_ALL=C sort -z | xargs -0 -r md5sum |
        sed 's#  \./#  #' > DEBIAN/md5sums
    INSTALLED_SIZE=$(du -sk --exclude=DEBIAN . | cut -f1)
    sed -i "s/^Installed-Size:.*/Installed-Size: $INSTALLED_SIZE/" DEBIAN/control
)
dpkg-deb --root-owner-group -b "$PACKAGE_DIR" "$OUTPUT_DEB"
