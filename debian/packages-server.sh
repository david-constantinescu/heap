#!/bin/bash
# Runs inside the server image being built: installs Debian and the packages in server/packages.txt.
set -euo pipefail
. /tmp/build/repos.sh
section() { sed -n "/^\[$1\]/,/^\[/p" /tmp/build/packages.txt | grep -vE '^(\[|#|$)'; }
wanted() {
  if [ "$arch" = arm64 ]; then
    section base | sed -e 's/^\(grub-efi\)-amd64/\1-arm64/' -e 's/^linux-image-amd64$/linux-image-arm64/' |
      grep -vxE 'intel-microcode|amd64-microcode'
  else
    section base
  fi
}
apt-get install -y --no-install-recommends dracut
apt-get update
# shellcheck disable=SC2046
apt-get install -y --no-install-recommends $(wanted)
