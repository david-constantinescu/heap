#!/bin/bash
# Runs inside the server image being built, after packages-server.sh: adds HeapOS itself and prepares the
# live system.
set -euo pipefail
/bin/bash /tmp/heapos/debian/install-server-files.sh /
kver=$(ls /usr/lib/modules | sort -V | tail -1)
systemctl enable NetworkManager systemd-resolved ssh chrony firewalld avahi-daemon tailscaled \
  heap-update.timer heap-live heap-fleet-apply heap-apps heap-apps-install heap-autoinstall heap-hostkeys fstrim.timer
systemctl set-default multi-user.target
# other computers find it by name
firewall-offline-cmd --add-service=mdns >/dev/null
/bin/bash /tmp/heapos/debian/finish-image.sh "$kver"
