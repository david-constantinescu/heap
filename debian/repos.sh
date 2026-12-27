# Sourced by packages.sh and packages-server.sh: Debian's components, backports, and the makers' own
# repositories for what Debian does not ship.
export DEBIAN_FRONTEND=noninteractive
# the container image leaves out documentation and translations; an installed system keeps them
rm -f /etc/dpkg/dpkg.cfg.d/docker /etc/apt/apt.conf.d/docker-clean /etc/apt/apt.conf.d/docker-gzip-indexes
arch=$(dpkg --print-architecture)
components="main contrib non-free non-free-firmware"
sed -i "s/^Components: .*/Components: $components/" /etc/apt/sources.list.d/debian.sources
printf 'Types: deb\nURIs: http://deb.debian.org/debian\nSuites: trixie-backports\nComponents: %s\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n' \
  "$components" > /etc/apt/sources.list.d/backports.sources
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl gnupg
install -d -m 755 /etc/apt/keyrings

repo() { # name key-address uri suite component
  curl -fsSL "$2" -o "/tmp/$1.key"
  if grep -q 'BEGIN PGP' "/tmp/$1.key"; then gpg --dearmor < "/tmp/$1.key" > "/etc/apt/keyrings/$1.gpg"
  else cp "/tmp/$1.key" "/etc/apt/keyrings/$1.gpg"; fi
  printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: %s\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/%s.gpg\n' \
    "$3" "$4" "$5" "$arch" "$1" > "/etc/apt/sources.list.d/$1.sources"
  rm -f "/tmp/$1.key"
}
repo tailscale https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg https://pkgs.tailscale.com/stable/debian trixie main
