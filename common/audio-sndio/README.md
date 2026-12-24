# Qubes audio agent for OpenBSD (sndio)

Sound played in the OpenBSD qube comes out of the audio VM (dom0 or sys-audio) the way a Linux qube's does,
and the microphone works when dom0 attaches it.

## What is here

| File | What it is |
|---|---|
| `libsndio/sio_qubes.c` | A new sndio device type `qubes/` that speaks the Qubes audio vchan protocol (version 3.4, the one shipped) |
| `sndio-qubes-device.patch` | Against sndio 1.10 (github.com/ratchov/sndio, commit 602b48f5): the `--enable-qubes` configure switch, the `qubes/` dispatch in `sio.c`, the start-up offer in `sndiod.c`, the recording-client hook in `sndiod/dev.c`, and the current `libsndio/sio_qubes.c` (kept byte-for-byte identical to standalone `libsndio/sio_qubes.c`) |
| `rc/openbsd/qubes_audio` | rc.d script for the agent |
| `build-audio-openbsd.sh` | How the agent was built on the OpenBSD build machine |

`sio_qubes.c` is built into a private sndiod (portable sndio 1.10) installed as
`/usr/local/libexec/qubes/qubes-audio-agent`. That sndiod replaces the guest's sound server, so every sndio
program plays through the audio VM with no change.

## How Linux does it (what this copies)

From qubes-gui-agent-linux (pipewire/qubes-pw-module.c, pulse/qubes-vchan-sink.h), qubes-gui-daemon
(pulse/pacat-simple-vchan.c) and qubes-core-admin-client (qvm_start_daemon.py):

- The guest is the vchan *server* on two ports to the audio VM's domain id, which dom0 writes into the
  guest's QubesDB as `/qubes-audio-domain-xid`: 4713 playback (the guest writes raw PCM), 4714 capture (the
  guest reads raw PCM and writes 32-bit control commands).
- Format fixed: s16le, 2 channels, 44100 Hz.
- Commands (guest to audio VM, on 4714): 0x00010004 hello, 0x00010001 / 0x00010000 capture start / stop,
  0x00020001 / 0x00020000 playback uncork / cork.
- The audio VM runs pacat-simple-vchan per guest. It quits for good if the guest closes a vchan, so the guest
  keeps them open for the life of the agent; if the audio VM restarts, the next open makes new servers.

Devices: `qubes/mic` (the default) plays and offers a microphone; capture start goes to the audio VM only
while a program records, as the Linux agent does, and dom0 still decides if the microphone is attached.
`qubes/0` plays only.

## Build

    git clone https://github.com/ratchov/sndio && cd sndio && git checkout 602b48f5
    patch -p1 < /path/to/sndio-qubes-device.patch
    cmp -s /path/to/libsndio/sio_qubes.c libsndio/sio_qubes.c
    ./configure --enable-static --enable-qubes --prefix=/usr/local
    make CFLAGS="-O2 -I<dir of libvchan.h and qubesdb-client.h>" LDFLAGS="-L<dir of libvchan-xen and libqubesdb>"
    install -m 755 sndiod/sndiod /usr/local/libexec/qubes/qubes-audio-agent

The OpenBSD Qubes agents are static, so `build-audio-openbsd.sh` builds `libvchan-xen.a` and `libqubesdb.a`
from the same pinned sources and changes the one configure `ldadd` line to
`-lvchan-xen -lqubesdb -lxenlab -lpthread`.

`sndiod` calls `_sio_qubes_preinit()` to open both vchans while starting, then drops root privileges to its
default unprivileged user (`_sndio`) before serving local clients. If the audio VM disconnects, the
unprivileged daemon exits non-zero so `rc` can restart it cleanly and re-open the vchans.

Install: `rc/openbsd/qubes_audio` to /etc/rc.d, then
`rcctl disable sndiod; rcctl stop sndiod; rcctl enable qubes_audio; rcctl start qubes_audio`.
In the template the agent package does this (qubes_late starts it after qubesdb).

## Known limits

- Volume stays in the audio VM (no sndio mixer control).
- A capture-only open with the microphone not attached gets no data (the audio VM sends nothing); duplex
  opens are fine.

Licence: ISC, as sndio (see LICENSE-NOTES.md at the top of this tree).
