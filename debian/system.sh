#!/bin/bash
# Runs inside the image being built (see Containerfile), after packages.sh: adds HeapOS itself and
# prepares the live system.
set -euo pipefail
tools=/tmp/build/tools
install -m755 "$tools/regreet" /usr/bin/regreet
install -m755 "$tools/nwg-drawer" /usr/bin/nwg-drawer
cp -r "$tools/themes/." /usr/share/themes/

npm install -g opencode-ai

kver=$(ls /usr/lib/modules | sort -V | tail -1)
# the Broadcom driver must have been built for this kernel, so Wi-Fi works from the stick (PCs only)
if dpkg -s broadcom-sta-dkms >/dev/null 2>&1; then
  dkms autoinstall -k "$kver" || true
  modinfo -k "$kver" wl >/dev/null || { cat /var/lib/dkms/broadcom-sta/*/build/make.log 2>/dev/null; exit 1; }
fi

getent group ydotool >/dev/null || groupadd -r ydotool
/bin/bash /tmp/heapos/debian/install-files.sh /
flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

systemctl enable NetworkManager bluetooth greetd keyd cups avahi-daemon tailscaled \
  fstrim.timer power-profiles-daemon heap-live heap-broadcom-wl heap-wifi-on heap-update.timer \
  heap-flatpaks.timer heap-adblock.timer heap-names.path heap-nvidia.timer heap-hostkeys ydotool-system
if [ -e /usr/lib/systemd/system/mbpfan.service ]; then systemctl enable mbpfan; fi
systemctl set-default graphical.target
# NetworkManager's own dnsmasq answers this computer's lookups (the ad blocker), and nothing waits for the network
systemctl mask systemd-resolved NetworkManager-wait-online >/dev/null 2>&1
systemctl disable ssh >/dev/null 2>&1 || true
# a text login on the login screen's console starts at the same moment and throws the automatic
# sign-in out (Ctrl+Alt+F2 still gives a console)
systemctl disable getty@tty1 >/dev/null 2>&1

/bin/bash /tmp/heapos/debian/finish-image.sh "$kver"
