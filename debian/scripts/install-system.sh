# ---- Debian edition ---------------------------------------------------------
# Comes after the Fedora edition's way of installing (the stick is copied to the drive) and replaces the two
# steps that differ: the account and settings, and how the new computer starts.

# the packages of this list that are installed
have() { local p; for p in "$@"; do in_target dpkg-query -W -f '${Status}' "$p" 2>/dev/null | grep -q ' installed$' && echo "$p"; done; return 0; }
take_out() { # packages...
  local found
  mapfile -t found < <(have "$@")
  [ ${#found[@]} -eq 0 ] || in_target env DEBIAN_FRONTEND=noninteractive apt-get remove -y -q "${found[@]}" >/dev/null
}

configure_system() {
  local group groups=sudo keys
  mount --rbind /dev "$mnt/dev" && mount --make-rslave "$mnt/dev"
  mount --rbind /sys "$mnt/sys" && mount --make-rslave "$mnt/sys"
  mount -t proc proc "$mnt/proc"
  mount -t tmpfs tmpfs "$mnt/run"
  # the search for other systems (os-prober) reads what udev knows about the drives
  mkdir -p "$mnt/run/udev" && mount --bind /run/udev "$mnt/run/udev"

  { echo "UUID=$root_uuid / btrfs subvol=root,compress=zstd:1,noatime 0 0"
    echo "UUID=$root_uuid /home btrfs subvol=home,compress=zstd:1,noatime 0 0"
    echo "UUID=$(blkid -s UUID -o value "$boot_part") /boot ext4 noatime 0 2"
    echo "UUID=$(blkid -s UUID -o value "$esp") /boot/efi vfat umask=0077 0 2"
  } > "$mnt/etc/fstab"
  if [ -n "$luks_uuid" ]; then
    echo "luks-$luks_uuid UUID=$luks_uuid none discard" > "$mnt/etc/crypttab"
  fi

  printf '%s\n' "$host_name" > "$mnt/etc/hostname"
  printf '127.0.0.1 localhost\n127.0.1.1 %s\n::1 localhost\n' "$host_name" > "$mnt/etc/hosts"
  # the chosen language; dates, times, numbers, paper and units stay American
  { echo "LANG=$locale"
    for group in TIME NUMERIC MONETARY PAPER MEASUREMENT ADDRESS TELEPHONE NAME; do echo "LC_$group=en_US.UTF-8"; done
  } > "$mnt/etc/locale.conf"
  # Debian's own tools read this name
  ln -sfn ../locale.conf "$mnt/etc/default/locale"
  ln -sfn "../usr/share/zoneinfo/$timezone" "$mnt/etc/localtime"
  printf '%s\n' "$timezone" > "$mnt/etc/timezone"
  printf '%s\n' "$keyboard" > "$mnt/etc/heap-keyboard"
  printf 'XKBMODEL="pc105"\nXKBLAYOUT="%s"\nBACKSPACE="guess"\n' "$keyboard" > "$mnt/etc/default/keyboard"
  mkdir -p "$mnt/etc/X11/xorg.conf.d"
  printf 'Section "InputClass"\n  Identifier "system-keyboard"\n  MatchIsKeyboard "on"\n  Option "XkbLayout" "%s"\nEndSection\n' \
    "$keyboard" > "$mnt/etc/X11/xorg.conf.d/00-keyboard.conf"

  mkdir -p "$mnt/etc/heap/local"
  cp "$work/machine.json" "$mnt/etc/heap/local/machine.json"
  printf '%s\n' "$config" > "$mnt/etc/heap/local/config-name"

  in_target systemd-machine-id-setup >/dev/null 2>&1
  for group in adm video audio dialout plugdev netdev users lp lpadmin scanner ydotool; do
    if in_target getent group "$group" >/dev/null; then groups=$groups,$group; fi
  done
  in_target useradd -m -s /bin/bash -c "$full_name" -G "$groups" "$username"
  if [ -n "$password_hash" ]; then
    printf '%s:%s\n' "$username" "$password_hash" | in_target chpasswd -e
  else
    printf '%s:%s\n' "$username" "$password" | in_target chpasswd
  fi
  awk -F: -v u="$username" '$1 == u && substr($2, 1, 1) == "$" { ok = 1 } END { exit !ok }' "$mnt/etc/shadow" ||
    die "The password for $username could not be set."
  mkdir -p "$mnt/var/lib/systemd/linger" && : > "$mnt/var/lib/systemd/linger/$username"
  mkdir -p "$mnt/etc/systemd/system/heap-update.service.d"
  printf '[Service]\nEnvironment=HEAP_NOTIFY_USER=%s\n' "$username" \
    > "$mnt/etc/systemd/system/heap-update.service.d/user.conf"
  if [ "$auto_login" = true ]; then
    printf '\n[initial_session]\ncommand = "uwsm start -e -D Hyprland hyprland-uwsm.desktop"\nuser = "%s"\n' \
      "$username" >> "$mnt/etc/greetd/config.toml"
  fi

  # remote access: who may log in, and whether the password works too (heap ssh changes this later)
  keys=$(ssh_keys | jq -r '.[]')
  if [ -n "$keys" ]; then
    in_target install -d -m 700 -o "$username" -g "$username" "/home/$username/.ssh"
    printf '%s\n' "$keys" > "$mnt/home/$username/.ssh/authorized_keys"
    in_target chown "$username:$username" "/home/$username/.ssh/authorized_keys"
    in_target chmod 600 "/home/$username/.ssh/authorized_keys"
  fi
  mkdir -p "$mnt/etc/ssh/sshd_config.d"
  rm -f "$mnt"/etc/ssh/sshd_config.d/10-heap-live.conf
  printf 'PermitRootLogin no\nPasswordAuthentication %s\n' "$([ "$ssh_password" = true ] && echo yes || echo no)" \
    > "$mnt/etc/ssh/sshd_config.d/10-heapos.conf"
  if [ "$ssh" = true ]; then in_target systemctl -q enable ssh; else in_target systemctl -q disable ssh || true; fi
  if [ "$auto_update" != true ]; then in_target systemctl -q disable heap-update.timer; fi

  # the live image carries the everyday apps, so that installing needs no network; take them out unless asked for
  if [ "$config" != heap-server ] && [ "${extras:-false}" != true ]; then
    say "Leaving out the everyday apps..."
    # shellcheck disable=SC2046
    take_out $(jq -r '.[] | if . == "snapshot" then "gnome-snapshot" else . end' "$mnt/usr/share/heapos/extras.json") ||
      echo "Some everyday apps could not be removed; the Store can remove them."
    in_target /usr/libexec/heapos/names || true # or their renamed menu entries stay behind
  fi

  if [ "$nonfree" != true ]; then
    : > "$mnt/etc/heap/no-nonfree"
    take_out broadcom-sta-dkms discord
  elif [ "$nvidia" = true ]; then
    echo "The NVIDIA driver is downloaded after the first start (heap set nvidia true)."
    : > "$mnt/etc/heap/want-nvidia"
  fi

  if [ "$config" = heap-server ]; then
    : > "$mnt/etc/heap/server"
    # a server keeps the ordinary resolver: the ad blocker's parts leave with the desktop
    rm -f "$mnt/etc/NetworkManager/conf.d/20-heap-dns.conf" "$mnt/etc/tmpfiles.d/heap-dns.conf"
    in_target systemctl -q unmask systemd-resolved
    in_target systemctl -q enable systemd-resolved
    in_target systemctl -q disable heap-adblock.timer || true
    if [ -f "$mnt/usr/share/heapos/desktop-packages.txt" ]; then
      say "Removing the desktop for the server edition..."
      # shellcheck disable=SC2046
      take_out $(cat "$mnt/usr/share/heapos/desktop-packages.txt")
      for f in network-manager openssh-server tailscale systemd-resolved; do
        [ -n "$(have "$f")" ] || die "Removing the desktop would have removed $f. Choose the desktop edition and report this."
      done
    fi
    in_target systemctl -q set-default multi-user.target
    rm -f "$mnt/etc/systemd/system/display-manager.service"
  fi
}

install_boot() {
  local kver extra target=x86_64-efi efi=x64
  [ "$(uname -m)" != aarch64 ] || { target=arm64-efi; efi=aa64; }
  kver=$(ls "$mnt/usr/lib/modules" | sort -V | tail -1)
  extra="quiet"
  [ -z "$luks_uuid" ] || extra="$extra rd.luks.uuid=luks-$luks_uuid"
  mkdir -p "$mnt/etc/default" "$mnt/etc/dracut.conf.d"
  # every later kernel gets an initramfs with what this computer needs
  { echo 'hostonly="yes"'; [ -z "$luks_uuid" ] || echo 'add_dracutmodules+=" crypt "'; } > "$mnt/etc/dracut.conf.d/heapos.conf"
  printf 'GRUB_TIMEOUT=2\nGRUB_DISTRIBUTOR="HeapOS"\nGRUB_DEFAULT=0\nGRUB_CMDLINE_LINUX_DEFAULT="%s"\nGRUB_CMDLINE_LINUX=""\n' \
    "$extra" > "$mnt/etc/default/grub"
  if [ "$disk_mode" != whole ]; then
    # the menu lists the other systems on this computer, and stays up long enough to choose
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=8/' "$mnt/etc/default/grub"
    echo 'GRUB_DISABLE_OS_PROBER=false' >> "$mnt/etc/default/grub"
  fi
  rm -f "$mnt"/boot/initrd.img-*
  in_target dracut --force "/boot/initrd.img-$kver" "$kver" >/dev/null 2>&1 || die "The initramfs could not be made."
  # EFI/debian, and also EFI/BOOT, where Macs and most computers look by themselves
  in_target grub-install --target="$target" --efi-directory=/boot/efi --bootloader-id=debian --force-extra-removable --no-nvram >/dev/null 2>&1 ||
    die "The start-up files could not be written."
  add_other_starts
  in_target update-grub >/dev/null 2>&1 || die "The start-up menu could not be written."
  grep -q "initrd.img-$kver" "$mnt/boot/grub/grub.cfg" || die "The start-up entry could not be written."
  in_target efibootmgr -q -c -d "$disk" -p "${esp##*[!0-9]}" -l "\\EFI\\debian\\shim$efi.efi" -L HeapOS >/dev/null 2>&1 || true
}
