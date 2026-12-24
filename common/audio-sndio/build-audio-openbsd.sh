#!/bin/ksh
# build-audio-openbsd.sh (first pass, 2026-12-11 UTC): the Qubes audio agent for OpenBSD, as run in
# the OpenBSD build machine under /build/audio. A record first; it runs again in a fresh /build/audio.
# Inputs:
#   /build/audio/in/qubes-audio-bsd-v1.tgz   sha256 1f6d32e26538d203ae3359caf685d9e345414cdb96eb96100b3e3fc7ed04bb16
#                                           (the files of common/audio-sndio/ in this tree)
#   /build/inbox/audio-obsd-in.tar           copied in: sndio-602b48f5.tar.gz (git archive of ratchov/sndio
#                                           602b48f5440e4951d50b3b164a8db5047beaaf48), sha256 c62fdaca...
#   /build/bd73/stage                        the guest agents' sources (vchan-xen 462339ee, qubesdb 54ce9b26 +
#                                           0001-0002, xl/ = Xen 4.20.1 subset): copied, never changed
# The OpenBSD guest agents are static (openbsd/agent-build/qubes-agents/qbuild.sh), so there is no libvchan-xen.so in the guest: we build
# libvchan-xen.a and libqubesdb.a from the same sources and link sndiod statically against them plus
# libxenlab.a. The one configure ldadd line becomes "-lvchan-xen -lqubesdb -lxenlab -lpthread".
set -eu
B=/build/audio; A=$B/agents
cd $B
mkdir -p up && tar xf /build/inbox/audio-obsd-in.tar -C up && (cd up && sha256 -C SHA256 sndio-602b48f5.tar.gz)
[ -d qubes-audio-bsd ] || tar xzf in/qubes-audio-bsd-v1.tgz
rm -rf agents && cp -Rp /build/bd73/stage agents
cd $A && rm -rf o bin lib && mkdir -p o lib
X=$A/xl; V=$A/qubes-core-vchan-xen/vchan; Q=$A/qubes-core-qubesdb
CF="-O2 -g -Wall -Wno-unused-parameter -Wno-unused-function -D_GNU_SOURCE -D_BSD_SOURCE -DHAVE_XC_DOMAIN_GETINFO_SINGLE -include $A/compat/openbsd-compat.h -I$A/compat -I$X/include -I$V -I$Q/include"
(cd xl && sh build.sh)
cc $CF -c $V/init.c -o o/v_init.o; cc $CF -c $V/io.c -o o/v_io.o
cc $CF -c compat/xc_shim.c -o o/v_xcshim.o; cc $CF -c compat/strchrnul.c -o o/v_strchrnul.o
cc $CF -DBACKEND_VMM_xen -c $Q/client/qdb-client.c -o o/qdbc.o
ar rcs lib/libvchan-xen.a o/v_*.o; ar rcs lib/libqubesdb.a o/qdbc.o; cp xl/libxenlab.a lib/
cd $B && rm -rf sndio && tar xzf up/sndio-602b48f5.tar.gz && cd sndio
patch -p1 -s < ../qubes-audio-bsd/sndio-qubes-device.patch
cp ../qubes-audio-bsd/libsndio/sio_qubes.c libsndio/sio_qubes.c
cmp -s ../qubes-audio-bsd/libsndio/sio_qubes.c libsndio/sio_qubes.c
sed -i 's|ldadd="$ldadd -lvchan-xen -lqubesdb"|ldadd="$ldadd -lvchan-xen -lqubesdb -lxenlab -lpthread"|' configure
./configure --enable-static --enable-qubes --prefix=/usr/local
make CFLAGS="-O2 -I$V -I$Q/include -I$A/compat -I$X/include" LDFLAGS="-L$A/lib" > ../build-obsd.log 2>&1
ls -l sndiod/sndiod && echo build-audio-ok
# Image: copy a template image, vnconfig, mount 'a', then
#   install -m 755 sndiod/sndiod -> /usr/local/libexec/qubes/qubes-audio-agent (strip)
#   install -m 555 qubes-audio-bsd/rc/openbsd/qubes_audio -> /etc/rc.d/qubes_audio
#   /etc/rc.conf.local: sndiod_flags=NO
#   /etc/rc.local, appended (qubesdb comes up in the background from rc.local, like qubes_gui):
#   (i=0; while ! /usr/local/bin/qubesdb-read /name >/dev/null 2>&1 && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done; /etc/rc.d/qubes_audio -f start) > /dev/null 2>&1 &
# Later versions changed only libsndio/sio_qubes.c (copied over sndio/libsndio/sio_qubes.c after the patch; then
# rm -f sndiod/sndiod aucat/aucat midicat/midicat and make again, because sndio's Makefiles do not relink the programs
# when libsndio.a changes): v2 POLLOUT only for room libsndio accepts; v3 microphone on demand (qubes/mic, with the
# sndiod/dev.c hook in the patch); v3.1-v3.3 QUBES_AUDIO_DEBUG and QUBES_AUDIO_REC_RING diagnostics; v3.4 whole-frame
# capture reads. The shipped source is v3.4 (libsndio/sio_qubes.c in this folder, sha256 f3870cd9...); its stripped
# build (sha256 e6d5ad81...) is the qubes-audio-agent the OpenBSD agent package pins (openbsd/agent/qubes-vm-agent/build-pkg.sh).
