#!/bin/sh
# qbuild.sh: build libvchan-xen, qubesdb and the qrexec agent on OpenBSD (lab); static against /root/xl/libxenlab.a
set -e
cd "$(dirname "$0")"; R=$PWD; X=/root/xl
V=$R/qubes-core-vchan-xen/vchan; Q=$R/qubes-core-qubesdb; E=$R/qubes-core-qrexec
rm -rf o bin; mkdir -p o bin
CF="-O2 -g -Wall -Wno-unused-parameter -Wno-unused-function -D_GNU_SOURCE -D_BSD_SOURCE -DHAVE_XC_DOMAIN_GETINFO_SINGLE -include $R/compat/openbsd-compat.h -I$R/compat -I$X/include -I$V -I$Q/include -I$E/libqrexec"
fail=0
c() { o=o/$1.o; shift; echo "cc $*" >&2; cc $CF "$@" -c -o $o || { echo "COMPILE-FAIL $*"; fail=1; }; }
c v_init $V/init.c; c v_io $V/io.c; c v_xcshim $R/compat/xc_shim.c; c v_strchrnul $R/compat/strchrnul.c
for f in db-cmds db-daemon db-core buffer; do c qdb_$f -DBACKEND_VMM_xen -I$Q/daemon $Q/daemon/$f.c; done
c qdbc -DBACKEND_VMM_xen $Q/client/qdb-client.c; c qdbcmd -DBACKEND_VMM_xen $Q/client/qubesdb-cmd.c
for f in unix-server ioall buffer exec txrx-vchan write-stdin replace remote process_io log toml open_logger vchan_timeout; do c q_$f -DUSE_XENSTORE_H $E/libqrexec/$f.c; done
for f in qrexec-agent qrexec-agent-data qrexec-fork-server qrexec-client-vm; do c a_$f -I$E/agent $E/agent/$f.c; done
[ $fail = 0 ] || { echo "qbuild: compile failures"; exit 1; }
ar rcs o/libq.a o/v_*.o o/q_*.o
L="o/libq.a $X/libxenlab.a -lpthread"
k() { n=$1; shift; cc -o bin/$n "$@" $L || { echo "LINK-FAIL $n"; fail=1; }; }
k qubesdb-daemon o/qdb_*.o
k qubesdb-cmd o/qdbcmd.o o/qdbc.o
k qrexec-agent o/a_qrexec-agent.o o/a_qrexec-agent-data.o
k qrexec-fork-server o/a_qrexec-fork-server.o o/a_qrexec-agent-data.o
k qrexec-client-vm o/a_qrexec-client-vm.o o/a_qrexec-agent-data.o
for t in read write rm multiread list watch; do ln -sf qubesdb-cmd bin/qubesdb-$t; done
[ $fail = 0 ] || { echo "qbuild: link failures" >&2; exit 1; }
echo qbuild-ok
