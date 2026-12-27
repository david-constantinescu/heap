#!/bin/bash
# Runs inside the image being built: installs Debian and the apps from packages.txt. Kept apart from
# system.sh so that changing HeapOS does not download everything again.
set -euo pipefail
. /tmp/build/repos.sh

section() { sed -n "/^\[$1\]/,/^\[/p" /tmp/build/packages.txt | grep -vE '^(\[|#|$)'; }

repo claude-code https://downloads.claude.ai/keys/claude-code.asc https://downloads.claude.ai/claude-code/apt/stable stable main
repo mozilla https://packages.mozilla.org/apt/repo-signing-key.gpg https://packages.mozilla.org/apt mozilla main
printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 100\n' > /etc/apt/preferences.d/mozilla
repo vscode https://packages.microsoft.com/keys/microsoft.asc https://packages.microsoft.com/repos/code stable main
[ "$arch" != amd64 ] || repo google-chrome https://dl.google.com/linux/linux_signing_key.pub https://dl.google.com/linux/chrome/deb stable main
# Chrome's and VS Code's packages would add their repository a second time
echo "code code/add-microsoft-repo boolean false" | debconf-set-selections
mkdir -p /etc/default && echo 'repo_add_once="false"' > /etc/default/google-chrome
# HeapOS has its own login screen and desktop: nothing may pull GNOME's in
printf 'Package: gdm3 gnome-shell gnome-session-bin\nPin: release *\nPin-Priority: -1\n' > /etc/apt/preferences.d/no-gnome
apt-get update

# ARM computers: other boot files, and none of the parts that exist only for PCs
wanted() {
  if [ "$arch" = arm64 ]; then
    section "$1" | sed -e 's/^\(grub-efi\)-amd64/\1-arm64/' -e 's/^linux-\(image\|headers\)-amd64$/linux-\1-arm64/' |
      grep -vxE 'broadcom-sta-dkms|intel-microcode|amd64-microcode|i965-va-driver|intel-media-va-driver-non-free|firmware-intel-graphics|firmware-intel-sound|google-chrome-stable|mbpfan'
  else
    section "$1"
  fi
}
# dracut first, so that the kernel does not bring initramfs-tools
apt-get install -y --no-install-recommends dracut
# shellcheck disable=SC2046
apt-get install -y --no-install-recommends $(wanted base)
# shellcheck disable=SC2046
apt-get install -y -t trixie-backports $(wanted backports)
# (same release as above: Hyprland brings a newer Mesa, and the rest of the desktop has to match it)
# shellcheck disable=SC2046
apt-get install -y -t trixie-backports $(wanted desktop)
mkdir -p /usr/share/heapos
{ wanted desktop; wanted backports | grep -vE '^(linux-|firmware-|intel-|amd64-|broadcom)'; } > /usr/share/heapos/desktop-packages.txt
