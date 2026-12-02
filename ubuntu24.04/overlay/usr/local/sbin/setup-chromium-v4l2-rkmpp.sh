#!/bin/bash
# Configure libv4l-rkmpp + patched libv4l2 for Chromium V4L2 hardware video decode.
set -euo pipefail

ARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH 2>/dev/null || true)"
[ -n "$ARCH" ] || ARCH="aarch64-linux-gnu"

LIBV4L2="$(readlink -f "/usr/lib/${ARCH}/libv4l2.so.0.0.0" 2>/dev/null || true)"
RKMPP_PLUGIN="/usr/lib/${ARCH}/libv4l/plugins/libv4l-rkmpp.so"
LOCAL_PLUGIN="/usr/local/lib/${ARCH}/libv4l/plugins/libv4l-rkmpp.so"

libv4l2_is_patched() {
	# grep -q closes the pipe early; with pipefail that SIGPIPEs strings and
	# falsely looks unpatched, so avoid a pipeline here.
	[ -n "$LIBV4L2" ] || return 1
	grep -q "V4L2_MEMORY_DMABUF" <(strings "$LIBV4L2" 2>/dev/null)
}

install_patched_libv4l() {
	local dir deb
	for dir in /packages/libv4l /packages/v4l-rkmpp; do
		[ -d "$dir" ] || continue
		for deb in \
			"$dir"/libv4l-0t64_*.deb \
			"$dir"/libv4lconvert0t64_*.deb \
			"$dir"/libv4l2rds0t64_*.deb \
			"$dir"/libv4l-rkmpp_*.deb; do
			[ -f "$deb" ] || continue
			echo "setup-chromium-v4l2-rkmpp: installing $(basename "$deb")"
			dpkg -i "$deb" >/dev/null 2>&1 || apt-get install -fy >/dev/null 2>&1
		done
	done
	LIBV4L2="$(readlink -f "/usr/lib/${ARCH}/libv4l2.so.0.0.0" 2>/dev/null || true)"
}

write_video_nodes() {
	cat > /dev/video-dec0 <<'EOF'
log-level=2
type=dec
codecs=VP8:VP9:H.264:H.265
max-width=3840
max-height=2160
EOF
	cat > /dev/video-enc0 <<'EOF'
type=enc
codecs=H.264:H.265
max-width=1920
max-height=1080
EOF
	chmod 660 /dev/video-dec0 /dev/video-enc0
	chown root:video /dev/video-dec0 /dev/video-enc0
}

fix_libv4l2_links() {
	[ -n "$LIBV4L2" ] || {
		echo "setup-chromium-v4l2-rkmpp: libv4l2.so.0.0.0 not found" >&2
		return 1
	}
	mkdir -p /usr/lib64
	ln -rsf "$LIBV4L2" /usr/lib/libv4l2.so
	ln -rsf "$LIBV4L2" /usr/lib64/libv4l2.so
}

install_chromium_wrapper() {
	local src="/usr/local/share/baicai/chromium-wrapper"
	local dst="/usr/lib/chromium/chromium-wrapper"
	[ -f "$src" ] || return 0
	[ -x /usr/lib/chromium/chromium-bin ] || return 0
	install -m 0755 "$src" "$dst"
}

install_rkmpp_plugin() {
	local src=""
	for candidate in "$RKMPP_PLUGIN" \
		/packages/libv4l/libv4l-rkmpp_*.deb \
		/packages/v4l-rkmpp/libv4l-rkmpp.so; do
		case "$candidate" in
		*.deb)
			if [ -f "$candidate" ]; then
				dpkg -x "$candidate" /tmp/libv4l-rkmpp-extract.$$
				src="/tmp/libv4l-rkmpp-extract.$$/usr/lib/${ARCH}/libv4l/plugins/libv4l-rkmpp.so"
				break
			fi
			;;
		*)
			[ -f "$candidate" ] && src="$candidate" && break
			;;
		esac
	done
	[ -n "$src" ] || {
		echo "setup-chromium-v4l2-rkmpp: libv4l-rkmpp.so not found" >&2
		return 1
	}
	mkdir -p "/usr/lib/${ARCH}/libv4l/plugins" \
		"/usr/local/lib/${ARCH}/libv4l/plugins" \
		/usr/lib64/libv4l/plugins
	if [ "$src" != "$RKMPP_PLUGIN" ]; then
		install -m 0644 "$src" "$RKMPP_PLUGIN"
	fi
	install -m 0644 "$RKMPP_PLUGIN" "$LOCAL_PLUGIN"
	install -m 0644 "$RKMPP_PLUGIN" /usr/lib64/libv4l/plugins/libv4l-rkmpp.so
	rm -rf /tmp/libv4l-rkmpp-extract.$$
}

if ! libv4l2_is_patched; then
	install_patched_libv4l || true
fi

write_video_nodes
fix_libv4l2_links
install_rkmpp_plugin
install_chromium_wrapper

if libv4l2_is_patched; then
	echo "setup-chromium-v4l2-rkmpp: configured video-dec0 and libv4l-rkmpp (patched libv4l2)"
else
	echo "setup-chromium-v4l2-rkmpp: WARNING: stock libv4l2 still in use; install patched libv4l-0t64 (+baicai1 DMABUF)" >&2
	echo "setup-chromium-v4l2-rkmpp: configured video-dec0 and libv4l-rkmpp" >&2
fi
