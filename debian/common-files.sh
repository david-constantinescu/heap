# Sourced by install-files.sh and install-server-files.sh after the Fedora script has put HeapOS's files
# into $root: what Debian needs differently. Safe to run any number of times.
version=$(. "$root/usr/lib/os-release" && echo "$VERSION_ID")
sed -e 's/^NAME=.*/NAME="'"$title"'"/' -e 's/^PRETTY_NAME=.*/PRETTY_NAME="'"$title"' (Debian '"$version"')"/' \
  "$root/usr/lib/os-release" > "$root/etc/os-release.new"
mv -f "$root/etc/os-release.new" "$root/etc/os-release"

install -m755 "$src/debian/scripts/helper.sh" "$root/usr/bin/heap-helper"
install -m755 "$src/debian/scripts/heap.sh" "$root/usr/bin/heap"
# the installer: the shared engine, the Fedora way of copying the stick, then Debian's account and boot steps
{ sed '/^main "\$@"$/d' "$src/scripts/install.sh"; cat "$src/fedora/scripts/install-system.sh" \
    "$src/debian/scripts/install-system.sh"; echo 'main "$@"'; } > "$root/usr/bin/heap-install"
sed -i '1i #!/bin/bash' "$root/usr/bin/heap-install"
chmod 755 "$root/usr/bin/heap-install"

# Debian calls the administrators' group sudo and the SSH service ssh
if [ -f "$root/usr/libexec/heapos/live-setup" ]; then
  sed -i -e 's/-G wheel/-s \/bin\/bash -G sudo/' -e 's/start sshd$/start ssh/' "$root/usr/libexec/heapos/live-setup"
fi
for f in "$root/usr/bin/heap-remote" "$root/usr/bin/heap-autoinstall"; do
  if [ -f "$f" ]; then sed -i -E '/systemctl/s/\bsshd\b/ssh/g' "$f"; fi
done
cp "$src/debian/files/usr/lib/systemd/system/heap-hostkeys.service" "$root/usr/lib/systemd/system/"
