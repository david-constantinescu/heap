#!/bin/bash
# The last steps of both images: finish-image.sh KERNEL-VERSION
set -euo pipefail
kver=$1
# no two computers may share the SSH keys made while building; heap-hostkeys makes each its own
rm -f /etc/ssh/ssh_host_*
rm -f /usr/sbin/policy-rc.d
# the installer copies this folder to the new computer's start-up partition
mkdir -p /boot/efi/EFI
# the initramfs that starts from the stick: every driver, and the live system support
dracut --force --no-hostonly --add "dmsquash-live" /boot/initramfs-live.img "$kver"
cp "/boot/vmlinuz-$kver" /boot/vmlinuz-live
apt-get clean
rm -rf /root/.npm /var/lib/apt/lists/*
