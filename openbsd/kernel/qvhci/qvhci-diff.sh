#!/bin/ksh
# apply qvhci(4) to an OpenBSD sys tree: qvhci-diff.sh SYS_TREE_ROOT (the dir holding sys/)
# v2: the cdevsw entry goes in the LAST slot (lab trees carry xencons/xendev after psp); the major is that slot's index
# (104 in /build/k12), and qubes.USBAttach's mknod must use it.
set -e
T=${1:?tree}; D=$(cd $(dirname $0) && pwd)
cp $D/qvhci.c $D/qvhcivar.h $T/sys/dev/usb/
grep -q 'qvhci' $T/sys/conf/files || cat >> $T/sys/conf/files <<'X'

# Qubes USB proxy virtual host controller (Development lab, 2026-12-11)
device	qvhci: usbus
attach	qvhci at root
file	dev/usb/qvhci.c			qvhci needs-flag
X
grep -q 'qvhci' $T/sys/arch/amd64/conf/GENERIC || cat >> $T/sys/arch/amd64/conf/GENERIC <<'X'

qvhci0	at root		# Qubes USB proxy host controller (Development lab)
usb*	at qvhci?
X
grep -q 'qvhci' $T/sys/kern/init_main.c || perl -0pi -e 's/(#if NVSCSI > 0\n\tconfig_rootfound\("vscsi", NULL\);\n#endif)/$1\n#if NQVHCI > 0\n\tconfig_rootfound("qvhci", NULL);\n#endif/' $T/sys/kern/init_main.c
grep -q '"qvhci.h"' $T/sys/kern/init_main.c || perl -0pi -e 's/(#include "vscsi.h"\n)/$1#include "qvhci.h"\n/' $T/sys/kern/init_main.c
grep -q 'qvhci' $T/sys/arch/amd64/amd64/conf.c || perl -0pi -e 's/(#include "vscsi.h"\n)/$1#include "qvhci.h"\ncdev_decl(qvhci);\n#define cdev_qvhci_init(c,n) { dev_init(c,n,open), dev_init(c,n,close), dev_init(c,n,read), dev_init(c,n,write), dev_init(c,n,ioctl), (dev_type_stop((*))) enodev, 0, (dev_type_mmap((*))) enodev, 0, 0, seltrue_kqfilter }\n/; s/(struct cdevsw\tcdevsw\[\] =\n\{.*?)\n\};/$1\n\tcdev_qvhci_init(NQVHCI,qvhci),\t\/* last slot: Qubes USB proxy (lab); count its major *\/\n};/s' $T/sys/arch/amd64/amd64/conf.c
grep -n qvhci $T/sys/conf/files $T/sys/arch/amd64/conf/GENERIC $T/sys/kern/init_main.c $T/sys/arch/amd64/amd64/conf.c
