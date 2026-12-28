
# ---- Lite edition -----------------------------------------------------------
# Everything above is shared with the other editions. Lite differs: Alpine is installed from the packages on
# the stick (no internet needed), HeapOS's files come from the stick's overlay, and old computers that
# start the BIOS way, with an MBR partition table, are supported too.

lite=1
zoneinfo=${HEAP_ZONEINFO:-/usr/share/zoneinfo}
min_bytes() { echo 8000000000; }
online() { return 0; }
load_keyboard() { :; }
uefi() { [ -d "${HEAP_EFI:-/sys/firmware/efi}" ]; }

eval "gpt_$(declare -f read_table)"
# an MBR table says nothing about where the drive ends: added, so that unused space can be found
read_table() {
  local table ss last
  table=$(gpt_read_table "$1") || return 1
  if [ "$(jq -r '.partitiontable.label // ""' <<<"$table")" = dos ]; then
    ss=$(jq -r '.partitiontable.sectorsize // 512' <<<"$table")
    last=$(($(lsblk -b -d -n -o SIZE "$1") / ss - 1))
    table=$(jq --argjson last "$last" '.partitiontable += {firstlba: 2048, lastlba: $last}' <<<"$table")
  fi
  printf '%s\n' "$table"
}

table_label() { read_table "$1" | jq -r '.partitiontable.label // ""'; }

eval "shared_$(declare -f check_disk)"
check_disk() {
  local label primaries
  shared_check_disk
  [ "$disk_mode" != whole ] || return 0
  label=$(table_label "$disk")
  if uefi; then
    [ "$label" = gpt ] || die "$disk was set up for the older (BIOS) way of starting. Start the stick that way (Legacy or CSM in the computer's settings) to install beside what is on it."
  else
    if read_table "$disk" | jq -e 'any(.partitiontable.partitions[]?; (.type | ascii_upcase) == "C12A7328-F81F-11D2-BA4B-00A0C93EC93B")' >/dev/null; then
      die "The system on $disk starts the UEFI way. Start the stick in UEFI mode to install beside it."
    fi
    if [ "$label" = dos ] && [ "$disk_mode" != partition ]; then
      primaries=$(read_table "$disk" | jq '[.partitiontable.partitions[]? | select((.node | capture("(?<n>[0-9]+)$").n | tonumber) <= 4)] | length')
      [ "$primaries" -lt 4 ] || die "$disk already has four partitions, the most this kind of drive allows. Replace one instead."
    fi
  fi
}

prepare_disk() {
  local root_part table first last num old
  esp=""
  if [ "$disk_mode" = whole ]; then
    for old in $(lsblk -ln -o PATH "$disk" | tail -n +2); do wipefs -q -a "$old" || true; done
    wipefs -q -a "$disk"
    if uefi; then
      sgdisk --zap-all "$disk" >/dev/null
      sgdisk -n1:0:+512M -t1:EF00 -c1:heap-esp -n2:0:0 -t2:8300 -c2:heap-root "$disk" >/dev/null
      esp=$(part_path "$disk" 1) root_part=$(part_path "$disk" 2)
    else
      printf 'label: dos\nstart=2048, type=83, bootable\n' | sfdisk -q "$disk" >/dev/null
      root_part=$(part_path "$disk" 1)
    fi
    partprobe "$disk" || true
    udevadm settle
  elif [ "$(table_label "$disk")" = gpt ]; then
    if uefi; then
      make_partitions "512 EF00 heap-esp" "0 8300 heap-root"
      esp=${new_parts[0]} root_part=${new_parts[1]}
    else
      # GRUB needs a little room of its own on such a drive
      if read_table "$disk" | jq -e 'any(.partitiontable.partitions[]?; (.type | ascii_upcase) == "21686148-6449-6E6F-744E-656564454649")' >/dev/null; then
        make_partitions "0 8300 heap-root"; root_part=${new_parts[0]}
      else
        make_partitions "1 EF02 heap-bios" "0 8300 heap-root"; root_part=${new_parts[1]}
      fi
    fi
  else
    # MBR: no partition is deleted or renumbered
    [ "$disk_mode" != shrink ] || shrink_partition
    if [ "$disk_mode" = partition ]; then
      root_part=$target_part
      num=${target_part##*[!0-9]}
      wipefs -q -a "$target_part"
      sfdisk -q --no-reread --no-tell-kernel --part-type "$disk" "$num" 83 >/dev/null
    else
      table=$(read_table "$disk")
      if [ "$disk_mode" = shrink ]; then
        first=$(jq -r --argjson at "$gap_start" "$region_def"'[regions[] | select(.start >= $at)] | sort_by(.start) | .[0].start // empty' <<<"$table")
        last=$(jq -r --argjson at "$gap_start" "$region_def"'[regions[] | select(.start >= $at)] | sort_by(.start) | .[0].end // empty' <<<"$table")
      else
        first=$(jq -r "$region_def"'regions[0].start // empty' <<<"$table")
        last=$(jq -r "$region_def"'regions[0].end // empty' <<<"$table")
      fi
      [ -n "$first" ] || die "There is no free space left on $disk. Nothing was changed."
      printf 'start=%s, size=%s, type=83\n' "$first" "$((last - first + 1))" |
        sfdisk -q --append --no-reread --no-tell-kernel --wipe never "$disk" >/dev/null
      root_part=$(read_table "$disk" | jq -r --argjson at "$first" '.partitiontable.partitions[] | select(.start == $at) | .node')
    fi
    partprobe "$disk" || true
    udevadm settle
    wipefs -q -a "$root_part" || true
  fi
  [ -z "$esp" ] || mkfs.vfat -F32 -n HEAPESP "$esp" >/dev/null
  mkfs.ext4 -q -F -L heaproot "$root_part"
  mount -t ext4 "$root_part" "$mnt"
  if [ -n "$esp" ]; then mkdir -p "$mnt/boot/efi"; mount -t vfat -o umask=0077 "$esp" "$mnt/boot/efi"; fi
  root_uuid=$(blkid -s UUID -o value "$root_part")
}

release_disk() {
  [ -e "$marker" ] || return 0
  umount -R "$mnt" >/dev/null 2>&1 || true
  mountpoint -q "$mnt" || rm -f "$marker"
}

in_target() { chroot "$mnt" "$@"; }

# where the stick's packages and overlay are
medium() {
  local d
  for d in ${HEAP_MEDIUM:-/media/*}; do [ -d "$d/apks" ] && { printf '%s' "$d"; return 0; }; done
  return 1
}

copy_system() {
  local from packages
  from=$(medium) || die "The HeapOS stick is not there: its packages are needed."
  mkdir -p "$mnt/etc/apk/keys" "$mnt/etc/mkinitfs" "$mnt/proc" "$mnt/sys" "$mnt/dev" "$mnt/run"
  cp /etc/apk/keys/* "$mnt/etc/apk/keys/"
  mount --rbind /dev "$mnt/dev" && mount --make-rslave "$mnt/dev"
  mount --rbind /sys "$mnt/sys" && mount --make-rslave "$mnt/sys"
  mount -t proc proc "$mnt/proc"
  # GRUB's search for other systems reads what udev knows about the drives
  mkdir -p "$mnt/run/udev" && mount --bind /run/udev "$mnt/run/udev"
  printf 'features="ata base ide scsi usb virtio ext4 nvme mmc kms keymap"\n' > "$mnt/etc/mkinitfs/mkinitfs.conf"
  packages=$(cat /etc/heap/packages-base /etc/heap/packages-extra /etc/heap/packages-install | grep -v '^#' | tr '\n' ' ')
  # shellcheck disable=SC2086
  apk add --root "$mnt" --initdb --no-network --no-progress --repositories-file /dev/null --repository "$from/apks" \
    $packages linux-lts linux-firmware-none || die "The system could not be copied from the stick."
  # HeapOS's own files, the same ones the stick itself runs
  tar -xzf "$(ls "$from"/*.apkovl.tar.gz | head -1)" -C "$mnt" || die "HeapOS's files could not be copied."
  mkdir -p "$mnt/lib/firmware"
  cp -a /lib/firmware/. "$mnt/lib/firmware/" 2>/dev/null || true
}

configure_system() {
  local group s
  rm -f "$mnt/etc/heap-live" "$mnt/etc/heap/live-extras" "$mnt/usr/share/applications/org.heapos.Installer.desktop" "$mnt/usr/bin/heap-install"
  { cat /etc/heap/packages-base /etc/heap/packages-extra /etc/heap/packages-install | grep -v '^#'; printf 'linux-lts\nlinux-firmware-none\n'; } > "$mnt/etc/apk/world"
  printf 'https://dl-cdn.alpinelinux.org/alpine/v3.22/main\nhttps://dl-cdn.alpinelinux.org/alpine/v3.22/community\n' > "$mnt/etc/apk/repositories"
  { echo "UUID=$root_uuid / ext4 rw,noatime 0 1"
    [ -z "$esp" ] || echo "UUID=$(blkid -s UUID -o value "$esp") /boot/efi vfat umask=0077 0 2"
  } > "$mnt/etc/fstab"
  printf '%s\n' "$host_name" > "$mnt/etc/hostname"
  printf '127.0.0.1 localhost %s\n::1 localhost\n' "$host_name" > "$mnt/etc/hosts"
  ln -sfn "../usr/share/zoneinfo/$timezone" "$mnt/etc/localtime"
  printf '%s\n' "$keyboard" > "$mnt/etc/heap-keyboard"
  printf '%s\n' "$config" > "$mnt/etc/heap/local/config-name"

  # the start-up services of an installed system, in place of the stick's
  for s in modloop savecache; do rm -f "$mnt/etc/runlevels/sysinit/$s" "$mnt/etc/runlevels/shutdown/$s"; done
  mkdir -p "$mnt/etc/runlevels/sysinit" "$mnt/etc/runlevels/boot"
  for s in hwdrivers; do ln -sfn "/etc/init.d/$s" "$mnt/etc/runlevels/sysinit/$s"; done
  for s in fsck root localmount swap; do ln -sfn "/etc/init.d/$s" "$mnt/etc/runlevels/boot/$s"; done

  in_target adduser -D -s /bin/sh -g "$full_name" "$username" || die "The account could not be made."
  for group in video audio input seat plugdev netdev wheel; do in_target addgroup "$username" "$group" 2>/dev/null || true; done
  if [ -n "$password_hash" ]; then
    printf '%s:%s\n' "$username" "$password_hash" | in_target chpasswd -e
  else
    printf '%s:%s\n' "$username" "$password" | in_target chpasswd
  fi
  awk -F: -v u="$username" '$1 == u && substr($2, 1, 1) == "$" { ok = 1 } END { exit !ok }' "$mnt/etc/shadow" ||
    die "The password for $username could not be set."
  # Alpine's root has no password at all, which is right for the stick and wrong for an installed system:
  # it is locked, and administering goes through doas with the account's own password
  in_target passwd -l root >/dev/null 2>&1 || die "The root account could not be locked."
  awk -F: '$2 == "" { open = 1 } END { exit open }' "$mnt/etc/shadow" || die "An account was left without a password."
  mkdir -p "$mnt/etc/doas.d"
  printf 'permit persist :wheel\npermit nopass :wheel cmd heap-helper\n' > "$mnt/etc/doas.d/heap.conf"
  # the password on the first console, or straight to the desktop when that was asked for
  if [ "$auto_login" = true ]; then
    sed -i "s|^tty1::.*|tty1::respawn:/sbin/agetty --autologin $username --noclear tty1 linux|" "$mnt/etc/inittab"
  else
    sed -i "s|^tty1::.*|tty1::respawn:/sbin/agetty --noclear tty1 linux|" "$mnt/etc/inittab"
  fi
}

install_boot() {
  local kver target
  kver=$(ls "$mnt/lib/modules" | grep -- -lts | sort -V | tail -1)
  [ -n "$kver" ] || die "The system on the drive has no kernel."
  in_target mkinitfs -c /etc/mkinitfs/mkinitfs.conf "$kver" >/dev/null 2>&1 || die "The initramfs could not be made."
  mkdir -p "$mnt/etc/default" "$mnt/boot/grub"
  printf 'GRUB_TIMEOUT=2\nGRUB_DISTRIBUTOR="HeapOS Lite"\nGRUB_CMDLINE_LINUX_DEFAULT="modules=sd-mod,usb-storage,ext4,nvme rootfstype=ext4 quiet"\n' \
    > "$mnt/etc/default/grub"
  if [ "$disk_mode" != whole ]; then
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=8/' "$mnt/etc/default/grub"
    echo 'GRUB_DISABLE_OS_PROBER=false' >> "$mnt/etc/default/grub"
  fi
  if uefi; then
    case "$(uname -m)" in x86_64) target=x86_64-efi ;; *) target=i386-efi ;; esac
    in_target grub-install --target="$target" --efi-directory=/boot/efi --removable --no-nvram >/dev/null 2>&1 ||
      die "The start-up files could not be written."
    in_target efibootmgr -q -c -d "$disk" -p "${esp##*[!0-9]}" -l "\\EFI\\BOOT\\BOOTX64.EFI" -L "HeapOS Lite" >/dev/null 2>&1 || true
  else
    in_target grub-install --target=i386-pc "$disk" >/dev/null 2>&1 || die "The start-up files could not be written."
  fi
  add_other_starts
  in_target grub-mkconfig -o /boot/grub/grub.cfg >/dev/null 2>&1 || die "The start-up menu could not be written."
  grep -q "vmlinuz-lts" "$mnt/boot/grub/grub.cfg" || die "The start-up entry could not be written."
}

install_system() {
  local f
  step 1 "Checking this computer"
  medium >/dev/null || die "Start the installer from the HeapOS stick: its packages are needed."
  check_disk
  step 2 "Writing your settings"
  step 3 "Checking the drive"
  check_disk
  step 4 "Preparing the drive"
  : > "$marker"
  prepare_disk
  step 5 "Installing HeapOS"
  copy_system
  step 6 "Setting up your account"
  configure_system
  step 7 "Finishing up"
  install_boot
  for f in /etc/NetworkManager/system-connections/*.nmconnection; do
    [ -f "$f" ] || continue
    install -d -m 700 "$mnt/etc/NetworkManager/system-connections"
    ( umask 077; sed '/^permissions=/d' "$f" > "$mnt/etc/NetworkManager/system-connections/${f##*/}" )
  done
  sync
  release_disk
  say "DONE HeapOS Lite is installed."
}

# Lite has one edition, no drive encryption and no SSH server: none of these is asked about.
config=heap-desktop encrypt=false nvidia=false nonfree=true extras=false ssh=false auto_update=true
accent='#0A84FF' locale=en_US.UTF-8
[ ! -r /etc/heap-keyboard ] || keyboard=$(cat /etc/heap-keyboard)
[ "$(id -u)" = 0 ] || [ "${HEAP_UNPRIVILEGED:-}" = 1 ] || exec doas heap-install "$@"
