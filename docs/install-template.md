# Installing the OpenBSD template (Qubes OS 4.3)

These steps run in dom0. They add one repo file and one public key; nothing else in dom0 changes.

1. Get the key and the repo file (`dom0/qubes-bsd-guests.repo` in this tree) into dom0 from a
   disposable qube, then check the fingerprint against docs/keys.md and the forum post:

       qvm-run -p disp-download 'cat RPM-GPG-KEY-qubes-bsd-guests' | sudo tee /etc/qubes/repo-templates/keys/RPM-GPG-KEY-qubes-bsd-guests >/dev/null
       gpg --show-keys /etc/qubes/repo-templates/keys/RPM-GPG-KEY-qubes-bsd-guests
       qvm-run -p disp-download 'cat qubes-bsd-guests.repo' | sudo tee /etc/qubes/repo-templates/qubes-bsd-guests.repo >/dev/null

2. List and install:

       qvm-template list --available --repoid=qubes-bsd-guests
       qvm-template install openbsd-8

   The template installs in HVM mode and needs nothing else in dom0.

The repository and key names are those of the project's template repository; this drop publishes only the
OpenBSD template in it. The full walk-through with checks is in [TESTER-GUIDE.md](TESTER-GUIDE.md).
