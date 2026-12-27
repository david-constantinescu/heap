#!/bin/bash
# The app grid with HeapOS's patch (a search lists the closest name first). Debian does not package
# nwg-drawer. Built on the building computer's own processor, also for ARM: emulated, Go takes hours.
set -euo pipefail
arch=${1:?usage: drawer.sh TARGET-ARCH}
[ "$arch" = "$(dpkg --print-architecture)" ] || dpkg --add-architecture "$arch"
echo "deb http://deb.debian.org/debian trixie-backports main" > /etc/apt/sources.list.d/backports.list
apt-get update
export DEBIAN_FRONTEND=noninteractive
apt-get install -y --no-install-recommends ca-certificates git pkg-config "crossbuild-essential-$arch" \
  "libgtk-3-dev:$arch" "libgtk-layer-shell-dev:$arch" "libgirepository1.0-dev:$arch"
apt-get install -y --no-install-recommends -t trixie-backports golang-go

case $arch in amd64) triplet=x86_64-linux-gnu ;; arm64) triplet=aarch64-linux-gnu ;; esac
git clone --depth 1 --branch v0.7.6 https://github.com/nwg-piotr/nwg-drawer /src
cd /src
git apply /tmp/nwg-drawer-rank.patch
# its GTK bindings are generated from a newer GLib than Debian 13 has: the release before them builds
GOTOOLCHAIN=auto go get github.com/diamondburned/gotk4/pkg@v0.3.1
GOARCH=$arch CGO_ENABLED=1 CC=$triplet-gcc PKG_CONFIG=$triplet-pkg-config GOTOOLCHAIN=auto \
  go build -p 3 -o /out/bin/nwg-drawer .
# its categories, style and icons, where the program looks for them
mkdir -p /out/share/nwg-drawer
cp -r desktop-directories img drawer.css /out/share/nwg-drawer/
