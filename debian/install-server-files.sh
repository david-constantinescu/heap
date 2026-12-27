#!/bin/bash
# Puts HeapOS Server's files into a Debian system: install-server-files.sh ROOT.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
root=${1:?usage: install-server-files.sh ROOT}
root=${root%/}
/bin/bash "$src/fedora/install-server-files.sh" "${root:-/}"
echo debian-server > "$root/usr/share/heapos/edition"
title="HeapOS Server"
. "$src/debian/common-files.sh"
