#!/bin/bash
# Puts HeapOS's own files into a Debian system: install-files.sh ROOT ("/" for this computer). The Fedora
# edition's script does almost all of it; what Debian needs differently comes after. Used while the image is
# built and again by `heap upgrade`.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
root=${1:?usage: install-files.sh ROOT}
root=${root%/}
/bin/bash "$src/fedora/install-files.sh" "${root:-/}"
echo debian > "$root/usr/share/heapos/edition"
title="HeapOS"
. "$src/debian/common-files.sh"

lib=/usr/lib/$(uname -m)-linux-gnu/libgtk4-layer-shell.so.0
sed -i "s|/usr/lib64/libgtk4-layer-shell.so.0|$lib|" "$root/usr/bin/heap-dock" "$root/usr/bin/heap-launcher-daemon"
cp -r --no-preserve=ownership "$src/debian/files/." "$root/"
# Fedora-only: the Broadcom package's own blacklist, and the CTF helper
rm -f "$root/etc/modprobe.d/broadcom-wl-blacklist.conf" "$root/usr/bin/heap-ctf-extras"
# ydotool is a service of the system here (Debian ships only a per-user one)
rm -f "$root/etc/systemd/system/ydotool.service.d/heapos.conf"
if [ -z "$root" ]; then systemctl --global disable ydotool.service >/dev/null 2>&1 || true; fi
