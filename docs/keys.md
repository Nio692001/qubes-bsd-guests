# Signing keys

Check each fingerprint here against the forum announcement before you trust it.
None of these keys is ever on a build machine.

| Key | Signs | Fingerprint / hash |
| --- | --- | --- |
| OpenPGP release key | the template RPM, the repository metadata, release tags, SHA256SUMS | `68A2907FEDF3499F11AC01172B878FCC2AE93423` (primary key; signatures are made by its signing subkey `983BF3F363E1F669CF4A3BB3194A4118655619FB`) |
| OpenBSD signify key | OpenBSD packages for updates outside the template | (later) |

The release key's name reads "Qubes BSD and Redox guests release key": the same key also signs the Redox guest releases, which are published from their own repository. The public key is `dom0/RPM-GPG-KEY-qubes-bsd-guests` in this tree.

The template in this drop carries its Qubes packages built in; their own package repository is switched off,
so no signify key is needed yet.
