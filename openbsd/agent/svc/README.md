# openbsd/agent/svc: inputs of the agent package taken from the guest service set

`build-pkg.sh` (in `../qubes-vm-agent/`) takes these files from this folder (its `CODE_GUEST/svc`) and checks each
against `SHA256SUMS` before it uses it. `SHA256SUMS` also lists files that this drop does not use from here
(`qubes.VMExec`, `qubes.VMRootExec`, the image's `rc.local.add`); the check skips files that are not present.

| File | Installed as | Mode |
|---|---|---|
| qubes-vmexec | /usr/local/bin/qubes-vmexec | 555 |
| qubes.VMRootExec.config | /etc/qubes/rpc-config/qubes.VMRootExec (no .config, as upstream's Makefile) | 644 |
| qubes.WaitForRunningSystem | /etc/qubes-rpc/qubes.WaitForRunningSystem | 755 |
| qubes.WaitForNetworkUplink | /etc/qubes-rpc/qubes.WaitForNetworkUplink | 755 |

Upstream, not stored (pin): **vmexec.py** from qubes-core-agent-linux v4.3.48 (signed tag), unchanged,
sha256 de491f0173b977ff63d612c5035e352de01c06e2a96b39336f71f39f0a5ee544, installed as
/usr/local/libexec/qubes/vmexec.py (444). `build-pkg.sh` takes its path as the third argument and checks the hash.
