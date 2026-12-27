#!/bin/sh
# make-iso.sh ROOT OUTPUT-FOLDER: pack the built system into a bootable UEFI ISO.
set -eu
root=$1 out=$2 work=$(mktemp -d)
case "$(uname -m)" in aarch64) efi=aa64 EFI=AA64 grubarch=arm64-efi ;; *) efi=x64 EFI=X64 grubarch=x86_64-efi ;; esac
label=HEAP_INSTALL   # the installer refuses to erase a drive with this label
mkdir -p "$work/iso/LiveOS" "$work/iso/images/pxeboot" "$work/iso/EFI/BOOT" "$work/iso/EFI/debian" "$work/iso/boot/grub" "$out"

cp "$root/boot/vmlinuz-live" "$work/iso/images/pxeboot/vmlinuz"
cp "$root/boot/initramfs-live.img" "$work/iso/images/pxeboot/initrd.img"
rm -f "${root:?}/boot/vmlinuz-live" "${root:?}/boot/initramfs-live.img" "${root:?}/.dockerenv"

# what Docker put in place of these while building
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"
printf 'heapos\n' > "$root/etc/hostname"
printf '127.0.0.1 localhost localhost.localdomain\n::1 localhost localhost.localdomain\n' > "$root/etc/hosts"
: > "$root/etc/machine-id"
find "${root:?}/var/log" -type f -delete
rm -rf "${root:?}"/tmp/* "${root:?}"/var/tmp/*

cp "$root/usr/lib/shim/shim$efi.efi.signed" "$work/iso/EFI/BOOT/BOOT$EFI.EFI"
cp "$root/usr/lib/grub/$grubarch-signed/gcd$efi.efi.signed" "$work/iso/EFI/BOOT/grub$efi.efi"
cp "$root/usr/lib/shim/mm$efi.efi.signed" "$work/iso/EFI/BOOT/mm$efi.efi"
cat > "$work/iso/boot/grub/grub.cfg" <<GRUB
set default=0
set timeout=3
insmod part_gpt
insmod iso9660
search --no-floppy --set=root --label $label
menuentry "HeapOS" {
  linux /images/pxeboot/vmlinuz root=live:CDLABEL=$label rd.live.image rd.live.overlay.overlayfs=1 quiet
  initrd /images/pxeboot/initrd.img
}
menuentry "HeapOS (safe graphics)" {
  linux /images/pxeboot/vmlinuz root=live:CDLABEL=$label rd.live.image rd.live.overlay.overlayfs=1 nomodeset
  initrd /images/pxeboot/initrd.img
}
GRUB
# Debian's signed GRUB looks in one of these, depending on how it was started
cp "$work/iso/boot/grub/grub.cfg" "$work/iso/EFI/BOOT/grub.cfg"
cp "$work/iso/boot/grub/grub.cfg" "$work/iso/EFI/debian/grub.cfg"

mksquashfs "$root" "$work/iso/LiveOS/squashfs.img" -comp zstd -Xcompression-level "${HEAP_COMPRESSION:-9}" \
  -b 131072 -noappend -quiet -no-progress

# the FAT partition that UEFI firmware (Macs included) starts from
mkdir -p "$work/fat/boot/grub" && cp -r "$work/iso/EFI" "$work/fat/" && cp "$work/iso/boot/grub/grub.cfg" "$work/fat/boot/grub/"
size=$(( $(du -sk "$work/fat" | cut -f1) + 2048 ))
mkfs.vfat -C -n HEAPEFI "$work/efi.img" "$size" >/dev/null
mcopy -s -i "$work/efi.img" "$work/fat/EFI" "$work/fat/boot" ::/

xorriso -as mkisofs -iso-level 3 -V "$label" -J -joliet-long -r -partition_offset 16 \
  -append_partition 2 C12A7328-F81F-11D2-BA4B-00A0C93EC93B "$work/efi.img" -appended_part_as_gpt \
  -eltorito-alt-boot -e --interval:appended_partition_2:all:: -no-emul-boot \
  -o "$out/heapos-debian-$(uname -m).iso" "$work/iso"
( cd "$out" && sha256sum heapos-debian-$(uname -m).iso > heapos-debian-$(uname -m).iso.sha256 )
rm -rf "${work:?}"
