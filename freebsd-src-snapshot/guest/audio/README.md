# Qubes audio agent for FreeBSD and OpenBSD guests (first pass)

Goal: audio playback and capture support for FreeBSD and OpenBSD guests. Sound played in the guest
comes out of the audio VM (dom0 or sys-audio) like a Linux qube's, and the
microphone works when dom0 attaches it.

## How Linux does it (what we copy)

Read from qubes-gui-agent-linux (pipewire/qubes-pw-module.c,
pulse/qubes-vchan-sink.h), qubes-gui-daemon (pulse/pacat-simple-vchan.c) and
qubes-core-admin-client (qvm_start_daemon.py):

- The guest is the vchan *server* on two ports to the audio VM's domain id,
  which dom0 writes into the guest's QubesDB as `/qubes-audio-domain-xid`.
  - 4713 playback: guest writes raw PCM (ring 0x10000).
  - 4714 capture: guest reads raw PCM, and writes 32-bit control commands.
- Format fixed: s16le, 2 channels, 44100 Hz.
- Commands (guest to audio VM, on 4714): 0x00010004 hello (sent first by the
  PipeWire agent; older audio VMs ignore it), 0x00010001 / 0x00010000 capture
  start / stop, 0x00020001 / 0x00020000 playback uncork / cork.
- The audio VM runs pacat-simple-vchan per guest (qvm-start-daemon, when the
  guest's `audiovm` is that VM and feature `audio` isn't false). It quits for
  good if the guest closes a vchan, so the guest must keep them open.

## What this adds

One C file, `libsndio/sio_qubes.c`: a new sndio device type `qubes/` that
speaks the protocol above. It is built into a private sndiod (portable sndio
1.10, ratchov/sndio 602b48f5) installed as
`/usr/local/libexec/qubes/qubes-audio-agent`. That sndiod replaces the
guest's sound server, so every sndio program plays through the audio VM with
no change. On FreeBSD, virtual_oss feeds `/dev/dsp` into it for OSS programs.

- `qubes/mic` (default since v3): playback and capture. Under sndiod the
  capture start goes to the audio VM only while a client records (sndiod
  reports its recording clients through `_sio_qubes_recusers`, a small
  hook in sndiod/dev.c), the same as the Linux agent; dom0 still decides if
  the microphone is attached.
- `qubes/0`: playback only. Never asks for the microphone.
- The vchans are offered when the agent starts and kept for its life; if the
  audio VM restarts, the next open makes new servers and the new
  pacat-simple-vchan connects (tested with the stand-in).
- Playback is clocked by what the audio VM takes from the ring; duplex
  capture follows the play clock and is filled with silence while dom0
  sends nothing.

`sndio-qubes-device.patch` (applies clean to 602b48f5): `--enable-qubes`
configure switch (links `-lvchan-xen -lqubesdb`), the `qubes/` dispatch in
sio.c, and the start-up offer in sndiod.c.

## Build in a guest builder

    git clone https://github.com/ratchov/sndio && cd sndio && git checkout 602b48f5
    git apply /path/to/sndio-qubes-device.patch
    cmp -s /path/to/libsndio/sio_qubes.c libsndio/sio_qubes.c
    ./configure --enable-static --enable-qubes \
        --prefix=/usr/local          # OpenBSD: add nothing else; sun backend not needed
    make CFLAGS="-O2 -I<dir of libvchan.h and qubesdb-client.h>" LDFLAGS="-L<dir of libvchan-xen and libqubesdb>"
    install -m 755 sndiod/sndiod /usr/local/libexec/qubes/qubes-audio-agent

Use the guest's own libvchan and qubesdb client (the ones qrexec already
uses). If the library names differ (for example `libvchan` instead of
`libvchan-xen`), change the one `ldadd` line in configure.

`sndiod` calls `_sio_qubes_preinit()` to open both vchans at startup and then
drops root privileges to its default unprivileged user (`_sndio`) before serving
local clients. On a lost audio VM link, the unprivileged daemon exits non-zero
so the `rc` supervisor restarts it to open fresh vchans.

OpenBSD: install `rc/openbsd/qubes_audio` to /etc/rc.d, then
`rcctl disable sndiod; rcctl stop sndiod; rcctl enable qubes_audio; rcctl start qubes_audio`.
Base libsndio programs (aucat, mpv, firefox) find it at the usual socket.

FreeBSD: install `rc/freebsd/qubes_audio` to /usr/local/etc/rc.d,
`sysrc qubes_audio_enable=YES`. sndio programs need the audio/sndio package's
libsndio (any 1.x, same protocol). For /dev/dsp, build virtual_oss from
github.com/hselasky/virtual_oss with its sndio backend (the base system's
virtual_oss in 15.x has no sndio backend) and install it as
/usr/local/libexec/qubes/virtual_oss; needs cuse(3).

## Test

On a guest: `aucat -i tone.wav` (play) and `aucat -o rec.wav` (record, with
`qubes/mic`). In the audio VM / dom0 the pacat-simple-vchan for the guest
shows a stream in `pactl list sink-inputs` while playing.

Here, without Xen: `test/` has a stand-in libvchan (shared-memory rings) and
a stand-in pacat-simple-vchan. Results on 11 Dec, Linux build:

- 3 s 1 kHz tone: the audio VM side received exactly 3.000 s of tone at
  999.8 Hz, no gaps; playback took 3.03 s wall time (clocked by the audio VM).
- Capture with qubes/mic: 2.8 s of the stand-in's 440 Hz recorded, no gaps.
- qubes/0 never sends capture start; corks when the client stops.
- Audio VM restart: open while it is down fails after 3 s (no hang); the
  next audio VM connects and playback works again.

## v2 (11 Dec): busy loop fixed

Early FreeBSD smoke testing showed ~56,000 poll wakeups and
~3,400 zero-byte writes in 2 s of playback. Cause: POLLOUT was reported
whenever the vchan ring had room, but the ring (64 KiB) is larger than
sndiod's buffer, and libsndio refuses writes past bufsz (sio_write's wused
limit), so sndiod woke and wrote nothing. v2 reports POLLOUT only for room
libsndio will accept (sio_qubes_room). Stand-in rerun: 0 zero-byte writes,
tone still 3.000 s at 999.8 Hz with no gaps. FreeBSD rc script now requires
qubes_agent (no FreeBSD image has qubes_qubesdb).

## Known limits (first pass)

- Volume stays in the audio VM (no sndio mixer control).
- A capture-only open with the microphone not attached gets no data
  (stalls) because the audio VM sends nothing; duplex opens are fine.
- The audio agent process runs in the guest under the name qubes-audio-agent.

## v3: microphone on by default, asked for on demand (11 Dec)

Initial v2 playback worked with `qubes/0`, which did not expose capture. Linux always offers a microphone source and asks the audio VM for
it only while something records. v3 does the same: the default is
`qubes/mic`; sndiod tells the device how many recording clients it has, and
the capture start/stop commands follow that count. Stand-in test: playback
alone sent no capture start; `aucat -o` sent start at its open and stop at
its close; 440 Hz recorded (99% non-silent), no sndiod panic.
FreeBSD: virtual_oss keeps its sndio stream open all the time, so /dev/dsp
recording stays off by default (`qubes_audio_oss_mic=NO`); sndio programs
record through the agent.
