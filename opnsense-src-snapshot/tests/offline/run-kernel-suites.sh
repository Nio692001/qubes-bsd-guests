#!/bin/sh
# tests/offline/run-kernel-suites.sh (2026-12-16): the qubes-vm-kernel-opnsense suites (test-kpkg-saved.sh G1a-G22,
# test-kpkg-hvm.sh, test-kernel-pkg.sh) and the direct helper suite (test-opn-kernel-modes.sh) on a Linux workstation,
# and the FreeBSD test-kern-pkg.sh suite, using packages build-kernel-pkg.sh makes from THIS tree with the offline pkg stand-in (tests/offline/bin/pkg) and
# fake kernels (marker OFFLINE-FAKE-FREEBSD-ELF + "hotplug_wait", fixture modules, LEGACY=0).
# An offline emulation: the builder run with the real pkg stays the gate. Last line: OFFLINE-KERNEL-SUITES: n suites ok, m failed.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
OFFLINE_ENV_SELF=$R/tests/offline/env.sh . "$R/tests/offline/env.sh"
W=$(mktemp -d "${TMPDIR:-/tmp}/offline-kpkg.XXXXXX") || exit 1
trap 'offline_cleanup; rm -rf "$W"' EXIT
K=$R/pkg/opn-kernel/pkg
mkk() { # DIR VERSIONTAG
	mkdir -p "$1/root/boot/kernel.pvh"
	printf 'OFFLINE-FAKE-FREEBSD-ELF\nFreeBSD 15.1-RELEASE-p8 #0 offline %s\nhw.xnb.hotplug_wait\n' "$2" > "$1/kernel-opn267-pvh"
	cp "$1/kernel-opn267-pvh" "$1/root/boot/kernel.pvh/kernel"
	for m in pf pflog pfsync carp if_enc; do echo "$m" > "$1/root/boot/kernel.pvh/$m.ko"; done
	echo hints > "$1/root/boot/kernel.pvh/linker.hints"
	{ echo "kernel-opn267-pvh: offline fake kernel ($2)"; echo "kernel $(sha256 -q "$1/kernel-opn267-pvh")"; } > "$1/BUILD.txt"
}
mkk "$W/k1" old; mkk "$W/k2" new
for v in 1:26.7.11_90 2:26.7.11_91; do
	o=$(LEGACY=0 sh "$K/build-kernel-pkg.sh" "$W/k${v%%:*}" "$W/out" "${v#*:}" 2>&1) || { echo "$o"; echo "OFFLINE-KERNEL-SUITES: build failed"; exit 1; }
	echo "$o" | tail -1
done
OLD=$W/out/qubes-vm-kernel-opnsense-26.7.11_90.pkg; NEW=$W/out/qubes-vm-kernel-opnsense-26.7.11_91.pkg
A=$R/pkg/qubes-vm-agent/flavor/opnsense
ok=0; bad=0
run() { # NAME CMD...
	n=$1; shift
	out=$("$@" </dev/null 2>&1); rc=$?
	printf '%s\n' "$out" | grep -E '^(PASS|FAIL)' | sed "s/^/  [$n] /"
	last=$(printf '%s\n' "$out" | tail -1)
	echo "$n: rc=$rc :: $last"
	if [ "$rc" = 0 ] && printf '%s\n' "$last" | grep -Eq '^TEST-.*: [1-9][0-9]* pass, 0 fail$' &&
		! printf '%s\n' "$out" | grep -Eq '^(FAIL|SKIP)'; then ok=$((ok+1)); else bad=$((bad+1)); fi
}
run test-kpkg-saved sh "$K/test-kpkg-saved.sh" "$OLD" "$NEW"
run test-kpkg-hvm sh "$K/test-kpkg-hvm.sh" "$NEW"
run test-kernel-pkg sh "$K/test-kernel-pkg.sh" "$OLD" "$NEW" "$A/usr/local/sbin/qubes-opn-netvm" "$A/usr/local/share/qubes/netvm/vif-route-qubes"
run test-opn-kernel-modes sh "$K/test-opn-kernel-modes.sh"
F=$R/pkg/qubes-vm-kernel-xen
if [ -d "$F" ]; then
	cp "$W/k1/kernel-opn267-pvh" "$W/k1/kernel"
	echo 'offline fixture' > "$W/k1/SERIES"
	sh "$F/build-kern-pkg.sh" "$W/k1" "$W/out" 15.1.0.1 || exit 1
	run test-kern-pkg sh "$F/test-kern-pkg.sh" "$W/out/qubes-vm-kernel-xen-15.1.0.1.pkg" "$W/k1"
fi
echo "OFFLINE-KERNEL-SUITES: $ok suites ok, $bad failed"; [ $bad = 0 ]
