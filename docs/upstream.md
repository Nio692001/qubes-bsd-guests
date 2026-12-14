# Fixes and reports sent upstream

Bugs found while making the OpenBSD guest work are reported to OpenBSD, with tests on real hardware. When an
upstream fix lands, this repo drops its own patch and carries the upstream change instead.

State words: **reported** = report sent to bugs@openbsd.org; **not yet reported** = local patch only.

Statuses last checked: (date, fill in before publishing).

## OpenBSD

Six reports went to bugs@openbsd.org on 25 Nov 2026, with no code attached. OpenBSD's bugs@ list does not
reply when a fix is committed, so each stays "reported" here until a matching commit is seen in the source
tree. The local fixes live in `openbsd/kernel-patches/`; they will be offered upstream in whatever form
OpenBSD developers ask for, given the project's policy on AI-written code.

| Report (bugs@, 25 Nov 2026) | State | This repo |
| --- | --- | --- |
| OpenBSD 8.0 cannot boot as a Xen PVH guest (seven separate faults) | reported | local patches |
| xnf(4) panics on a KASSERT when the backend falls 255 transmit buffers behind | reported | local patch |
| xen(4) "page full" panic in the grant table when booted by Xen's OVMF | reported | local patch |
| xen(4) panics at device detach when a backend keeps a grant mapped | reported | local patch |
| xbf(4) ignores the backend's Closing state, so disk detach times out and a PVH guest panics | reported | local patch |
| xen(4) never writes control/feature-poweroff, so the toolstack can't shut down a PVH guest | reported | local patch |
| xnf(4) lost-wakeup race (no barrier before the event-index read) | not yet reported | local patch |

Links to the bugs@ archive messages: (fill in from marc.info before publishing).

## Qubes OS

The patches to Qubes sources (`common/`) are not yet submitted upstream.
