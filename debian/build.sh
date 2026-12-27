#!/bin/sh
# Builds the HeapOS Debian edition ISO (Debian 13 with backports). Same needs as fedora/build.sh.
#    ./debian/build.sh [OUTPUT-FOLDER]      HEAP_PLATFORM=linux/arm64 for 64-bit ARM
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
out=${1:-$here/../out}
flavour=${HEAP_FLAVOUR:-}   # "" or "-server", set by build-server.sh
mkdir -p "$out"
engine=$(command -v docker || command -v podman) || { echo "Docker or Podman is needed." >&2; exit 1; }
# always named: after an ARM build the base image tag points at the ARM one
platform=--platform=${HEAP_PLATFORM:-linux/amd64}
progress=""; case "$engine" in *docker) progress=--progress=plain ;; esac
file=$here/Containerfile; [ -z "$flavour" ] || file=$here/Containerfile.server
# shellcheck disable=SC2086
DOCKER_BUILDKIT=1 "$engine" build $progress $platform -f "$file" -t "heapos-debian$flavour-iso" "$here/.."
# shellcheck disable=SC2086
id=$("$engine" create $platform "heapos-debian$flavour-iso" true)
trap '"$engine" rm "$id" >/dev/null' EXIT
"$engine" cp "$id:/out/." "$out/"
ls -lh "$out"
