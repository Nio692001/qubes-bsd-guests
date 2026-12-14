#!/bin/sh
# build.sh: compile the Xen userland libraries needed for vchan on OpenBSD (lab)
set -e
cd "$(dirname "$0")"
rm -rf o; mkdir o
I="-I$PWD/include"
CF="-O2 -Wall -Wno-unused-function -Wno-unused-variable -DXEN_RUN_STORED=\"/var/run/xenstored\" -DXEN_LIB_STORED=\"/var/lib/xenstored\""
c() { d=$1; shift; for f in "$@"; do echo "cc $d/$f"; cc $CF $I -Isrc/$d -c src/$d/$f -o o/${d}_${f%.c}.o; done; }
c toollog xtl_core.c xtl_logger_stdio.c
c toolcore handlereg.c
c evtchn core.c openbsd.c
c gnttab gnttab_core.c gntshr_core.c openbsd.c
CF="$CF -DUSE_PTHREAD" c store xs.c
c vchan init.c io.c
ar rcs libxenlab.a o/*.o
cc $CF $I -o vchan-node src/node.c libxenlab.a -lpthread
echo build-ok
