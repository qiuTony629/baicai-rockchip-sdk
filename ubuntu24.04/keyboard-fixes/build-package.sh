#!/bin/bash
# Native Noble ARM64 build; the SDK image consumes the resulting deb directly.
set -euo pipefail
if [ "$#" -ne 3 ]; then
    echo "Usage: $0 ORIGINAL_NOBLE_DEB NEW_WORK_DIR OUTPUT_DIR" >&2
    exit 2
fi
fixes_dir=$(cd -- "$(dirname -- "$0")" && pwd)
base_deb=$(realpath "$1")
work_dir=$(realpath -m "$2")
output_dir=$(realpath -m "$3")
. /etc/os-release
[ "$VERSION_CODENAME" = noble ]
[ "$(dpkg --print-architecture)" = arm64 ]
[ "$(dpkg-deb -f "$base_deb" Package)" = maliit-keyboard ]
[ "$(dpkg-deb -f "$base_deb" Version)" = 2.3.1-5build2 ]
[ "$(dpkg-deb -f "$base_deb" Architecture)" = arm64 ]
printf '%s  %s\n' f19330d90155f822db685ccab606e062770a64a9c3f1d4f67a27862a29c93aa8 "$base_deb" | sha256sum -c -
(cd "$fixes_dir" && sha256sum -c SHA256SUMS)
# Refuse to remove or silently reuse someone else's source/build directory.
mkdir "$work_dir"
mkdir -p "$output_dir"
tar -xJf "$fixes_dir/maliit-keyboard-2.3.1.tar.xz" -C "$work_dir"
source_dir="$work_dir/keyboard-2.3.1"
for source_patch in "$fixes_dir"/*.patch; do
    patch --batch --fuzz=0 -d "$source_dir" -p1 < "$source_patch"
done
cp "$fixes_dir/regression.cpp" "$source_dir/lubancat-regression.cpp"
cat "$fixes_dir/regression.cmake" >> "$source_dir/CMakeLists.txt"
cmake -S "$source_dir" -B "$work_dir/build" \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib/aarch64-linux-gnu -Denable-tests=OFF
cmake --build "$work_dir/build" -j"${BUILD_JOBS:-2}" --target \
    lubancat-keyboard-regression zh-hansplugin maliit-keyboard maliit-keyboard-plugin
# Tests use their own cwd: libpinyin writes its user dictionary there.
mkdir "$work_dir/test-data"
(
    cd "$work_dir/test-data"
    export QT_LOGGING_RULES='*.debug=false'
    timeout 30 "$work_dir/build/lubancat-keyboard-regression" queue \
        "$work_dir/build/libzh-hansplugin.so"
    timeout 30 "$work_dir/build/lubancat-keyboard-regression" boundary \
        "$work_dir/build/libzh-hansplugin.so"
    timeout 30 "$work_dir/build/lubancat-keyboard-regression" backspace \
        "$work_dir/build/libzh-hansplugin.so"
) 2>&1 | tee "$work_dir/regression.log"

# Preserve Noble's QML, dictionaries, translations and maintainer scripts.
# Replace all binaries that embed WordEngine, plus the pinyin plugin.
package_dir="$work_dir/package"
dpkg-deb -R "$base_deb" "$package_dir"
install -m 0755 "$work_dir/build/maliit-keyboard" "$package_dir/usr/bin/maliit-keyboard"
install -m 0644 "$work_dir/build/libmaliit-keyboard-plugin.so" \
    "$package_dir/usr/lib/aarch64-linux-gnu/maliit/plugins/libmaliit-keyboard-plugin.so"
install -m 0644 "$work_dir/build/libzh-hansplugin.so" \
    "$package_dir/usr/lib/aarch64-linux-gnu/maliit/keyboard2/languages/zh-hans/libzh-hansplugin.so"
strip --strip-unneeded "$package_dir/usr/bin/maliit-keyboard" \
    "$package_dir/usr/lib/aarch64-linux-gnu/maliit/plugins/libmaliit-keyboard-plugin.so" \
    "$package_dir/usr/lib/aarch64-linux-gnu/maliit/keyboard2/languages/zh-hans/libzh-hansplugin.so"
install -m 0644 "$fixes_dir/0001-candidate-safety.patch" \
    "$package_dir/usr/share/doc/maliit-keyboard/lubancat-candidate-safety.patch"
install -m 0644 "$fixes_dir/0002-pinyin-disable-preedit-reentry.patch" \
    "$package_dir/usr/share/doc/maliit-keyboard/lubancat-pinyin-backspace.patch"
python3 - "$package_dir" <<'PY'
import hashlib
from pathlib import Path
import re
import sys
root = Path(sys.argv[1])
control = root / 'DEBIAN/control'
text = control.read_text().replace('Version: 2.3.1-5build2\n',
                                   'Version: 2.3.1-5build2+lubancat2\n')
files = sorted(p for p in root.rglob('*')
               if p.is_file() and not p.is_symlink() and 'DEBIAN' not in p.relative_to(root).parts)
size = sum((p.stat().st_size + 1023) // 1024 for p in files)
text = re.sub(r'^Installed-Size: .*$', f'Installed-Size: {size}', text, flags=re.M)
control.write_text(text)
(root / 'DEBIAN/md5sums').write_text(''.join(
    f'{hashlib.md5(p.read_bytes()).hexdigest()}  {p.relative_to(root)}\n' for p in files))
PY
dpkg-deb --root-owner-group -Zxz -z6 --build "$package_dir" \
    "$output_dir/maliit-keyboard_2.3.1-5build2+lubancat2_arm64.deb"
sha256sum "$base_deb" "$output_dir/maliit-keyboard_2.3.1-5build2+lubancat2_arm64.deb"
