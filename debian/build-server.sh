#!/bin/sh
# Builds the HeapOS Server (Debian) ISO.    ./debian/build-server.sh [OUTPUT-FOLDER]
HEAP_FLAVOUR=-server exec "$(dirname -- "$0")/build.sh" "$@"
