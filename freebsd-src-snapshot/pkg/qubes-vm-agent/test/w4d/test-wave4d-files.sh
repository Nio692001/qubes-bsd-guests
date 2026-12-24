#!/bin/sh
# Input list for Wave 4D syntax and provenance checks. --list prints paths relative to the checkout.
set -eu
cd "$(dirname "$0")/../../../../.."
files() {
cat <<'FILES'
freebsd-src-snapshot/build/base/meminfo.sh
freebsd-src-snapshot/build/base/quiet-login.sh
freebsd-src-snapshot/build/base/test-quiet-login.sh
freebsd-src-snapshot/build/build-agents-from-source.sh
freebsd-src-snapshot/build/image/mkimg-tmplx-freebsd-rel.sh
freebsd-src-snapshot/guest/audio/rc/freebsd/qubes_audio
freebsd-src-snapshot/guest/meminfo/qubes_meminfo
freebsd-src-snapshot/pkg/qubes-vm-agent/build-pkg.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes/post-install.d/10-qubes-agent-features.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.PostInstall
freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBAttach
freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBDetach
freebsd-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.WaitForNetworkUplink
freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/bin/qvm-features-request
freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-update-env
freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-update-run
freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-user-calls-setup
freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-vmshell-hook
freebsd-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/upgrades-installed-check
freebsd-src-snapshot/pkg/qubes-vm-agent/files/usr/local/etc/rc.d/qubes_meminfo
freebsd-src-snapshot/pkg/qubes-vm-agent/files/usr/local/etc/rc.d/qubes_update_check
freebsd-src-snapshot/pkg/qubes-vm-agent/files/usr/local/etc/rc.d/qubes_updates_proxy
freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/qubes-rpc/qubes.SetDateTime
freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/qubes-rpc/qubes.UpdatesProxy
freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-sync-time
freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-updates-proxy
freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/sbin/qubes-rw-setup
freebsd-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/usr/local/etc/rc.d/qubes_rw_late
freebsd-src-snapshot/pkg/qubes-vm-agent/lib/build-lib.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/rc.d/qubes_agent
freebsd-src-snapshot/pkg/qubes-vm-agent/test/package-checks.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/test/w4d/test-build-policy.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/test/w4d/test-package-checks.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/test/w4d/test-update-lock-leak.sh
freebsd-src-snapshot/pkg/qubes-vm-agent/test/w4d/test-updates-proxy-filter.py
freebsd-src-snapshot/pkg/qubes-vm-agent/test/w4d/test-wave4d-files.sh
freebsd-src-snapshot/pkg/source-lib.sh
openbsd/agent/qubes-vm-agent/build-pkg.sh
openbsd/agent/qubes-vm-agent/files/etc/qubes/post-install.d/10-qubes-agent-features.sh
openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.PostInstall
openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.ResizeDisk
openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBAttach
openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBDetach
openbsd/agent/qubes-vm-agent/files/etc/qubes-rpc/qubes.UpdatesProxy
openbsd/agent/qubes-vm-agent/files/etc/rc.d/qubes_audio
openbsd/agent/qubes-vm-agent/files/etc/rc.d/qubes_update_check
openbsd/agent/qubes-vm-agent/files/usr/local/bin/qvm-features-request
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-clock-setup
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-home-fill
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-late-setup
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-late-start
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-preadopt
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-time-cron
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-update-check-loop
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-update-env
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-update-run
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-updates-proxy
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-user-calls-setup
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-vmshell-hook
openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/upgrades-installed-check
openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-adopt
openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-rw-setup
openbsd/agent/qubes-vm-agent/files/usr/local/sbin/qubes-supervise
openbsd/agent/qubes-vm-agent/overlay-0618/etc/qubes-rpc/qubes.SetDateTime
openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/bin/qvm-open-in-vm
openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/libexec/qubes/qubes-user-filecopy
openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/libexec/qubes/qubes-user-iconupdater
openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/libexec/qubes/qubes-user-openinvm
openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/libexec/qubes/qubes-user-openurl
openbsd/agent/qubes-vm-agent/overlay-0618/usr/local/sbin/qubes-sync-time
openbsd/agent/qubes-vm-agent/tests-w4d/test-leak-guard.sh
openbsd/agent/qubes-vm-agent/tests-w4d/test-mkimg-secrets.sh
openbsd/agent/qubes-vm-agent/tests-w4d/test-mkimg-select.sh
openbsd/agent/qubes-vm-agent/tests-w4d/test-preadopt-auth.sh
openbsd/agent/qubes-vm-agent/tests-w4d/test-services.py
openbsd/agent/qubes-vm-agent/tests-w4d/test-update-run-lock.sh
openbsd/agent/qubes-vm-agent/tests-w4d/test-update-run-unadopt.sh
openbsd/agent/release/leak-guard.sh
openbsd/agent/svc/qubes.WaitForNetworkUplink
openbsd/template/mkimg-tmplx-openbsd-rel.sh
openbsd/user-qrexec/qvm-open-in-vm.in
opnsense-src-snapshot/build/build-agents-from-source.sh
opnsense-src-snapshot/guest/meminfo/qubes_meminfo
opnsense-src-snapshot/pkg/qubes-vm-agent/build-pkg.sh
opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes/post-install.d/10-qubes-agent-features.sh
opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.PostInstall
opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBAttach
opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.USBDetach
opnsense-src-snapshot/pkg/qubes-vm-agent/files/etc/qubes-rpc/qubes.WaitForNetworkUplink
opnsense-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/bin/qvm-features-request
opnsense-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-update-env
opnsense-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-update-run
opnsense-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/qubes-vmshell-hook
opnsense-src-snapshot/pkg/qubes-vm-agent/files/opt/qubes/libexec/upgrades-installed-check
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/qubes-rpc/qubes.SetDateTime
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/etc/qubes-rpc/qubes.UpdatesProxy
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-sync-time
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-updates-proxy
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/opt/qubes/bin/qubes-vmexec
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/etc/rc.syshook.d/start/52-qubes-updates-proxy
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/etc/rc.syshook.d/start/55-qubes-meminfo
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/etc/rc.syshook.d/start/60-qubes-update
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/etc/rc.syshook.d/start/61-qubes-readvertise
opnsense-src-snapshot/pkg/qubes-vm-agent/flavor/opnsense/usr/local/etc/rc.syshook.d/start/62-qubes-sync-time
opnsense-src-snapshot/pkg/qubes-vm-agent/lib/build-lib.sh
opnsense-src-snapshot/pkg/qubes-vm-agent/repo/legacy-manifest.sh
opnsense-src-snapshot/pkg/source-lib.sh
FILES
}
if [ "${1:-}" = --list ]; then files; exit 0; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' INT TERM HUP
export PYTHONDONTWRITEBYTECODE=1
files > "$tmp/list"
set --
while IFS= read -r file; do
    [ -f "$file" ] || exit 1
    case "$file" in
    *.py|*/qubes-updates-proxy) PYTHONPYCACHEPREFIX=$tmp python3 -B -m py_compile "$file" ;;
    *) sh -n "$file"; bash -n "$file" ;;
    esac
    set -- "$@" "$file"
done < "$tmp/list"
python3 -B -I tools/provenance/provenance.py scan "$@"
echo "PASS syntax and provenance for $# files"
