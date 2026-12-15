#!/bin/ksh
# mkimg-tmplx-openbsd.sh -- the OpenBSD TESTER TEMPLATE (owner's decision 2026-12-13: one template per guest OS,
# with X built in; no separate GUI template). An OpenBSD template image made only
# from what testers get: a copy of the template base image (pinned by sha256), the
# four signed X sets (xbase, xfont, xserv, xshare 8.0; signify-checked), fontconfig's conf.d links
# from the base's xetc (without them "monospace" is DejaVu Math), then the packaged agent,
# kernel and GUI agent from a package catalogue (REPO) installed with
# the agent tgz's own qubes-adopt, as testers and the test bench do. No overlay files.
# Why: fresh OpenBSD templates have no /usr/X11R6, and three of the X sets are over the Salt cap.
# TAG / IMGNAME / REPO choose the tag, the image file and the catalogue dir; DRYRUN=1 checks inputs only.
# Never touches /build/k5 (read only), the catalogue (copied), vnd0, or this builder's own root.
# RELEASE COPY (tester drop 1, 2026-12-13; mkimg-tmplx-openbsd-rel.sh): the HVM base image (MBR, boots under
# SeaBIOS: Qubes HVM with kernel none), the release packages from an UNSIGNED local catalogue (REPO, with SHA256; agent
# and kernel release builds, GUI 0.1.0.7 unsigned; png, libunistring, libiconv signed by OpenBSD) installed with
# pkg_add -D unsigned and no lab key; then lab leftovers of the base removed (the lab AI exec service, adopt backups,
# build logs), comment-only scrub of rc.local and qubes-xnb-net, free space zero-filled, and a leftover scan.
# RELEASE 2 (tester drop 2, 2026-12-14): the same steps with agent 0.1.6.20, kernel 8.0.35.11 and GUI 0.1.0.11;
# checks the installed kernel (KSHA) and that the agent's package-repository config stays off; template login
# shells get the updates proxy (/etc/profile); qubes-xnb-net is no longer edited here (the package ships it clean).
# Ends "MKIMG-TMPLX: ok" or "MKIMG-TMPLX: FAIL <step>"; log $WORK/log/mk$TAG.log.
# Settings (published copy: the private build's lab paths are settings here):
#   BASE  the OpenBSD 8.0 HVM base image (MBR), BSUM its sha256; WORK a work directory; XSETS the directory with the
#   signed X sets and SHA256.sig; REPO the local package catalogue (with SHA256); KSHA the release bsd.xen's sha256.
B=${BASE:?set BASE}; BSUM=${BSUM:?set BSUM}
TAG=${TAG:-img-tmplx-obsd-rel1}; W=${WORK:?set WORK}; I=$W/${IMGNAME:-obsd-img-tmplx-rel1}.raw; M=$W/mnt; IN=${XSETS:?set XSETS}; V=vnd3
REPO=${REPO:?set REPO}
mkdir -p $W/log $W $M
exec > $W/log/mk$TAG.log 2>&1
set -x
fail() { set +x; echo "MKIMG-TMPLX: FAIL $1"; umount $M 2>/dev/null; vnconfig -u $V 2>/dev/null; exit 1; }
echo "start $(date)"
vnconfig -l | grep -q "^$V: not in use" || fail "$V-busy"
[ "$(sha256 -q $B)" = "$BSUM" ] || fail pin-base
(cd $IN && signify -C -p /etc/signify/openbsd-80-base.pub -x $IN/SHA256.sig xbase80.tgz xfont80.tgz xserv80.tgz xshare80.tgz) || fail signify-x
A=$(ls $REPO/qubes-vm-agent-[0-9]*.tgz 2>/dev/null | tail -1); G=$(ls $REPO/qubes-vm-gui-agent-[0-9]*.tgz 2>/dev/null | tail -1)
[ -n "$A" ] && [ -n "$G" ] && [ -f $REPO/SHA256 ] || fail "no-catalogue-$REPO"
(cd $REPO && sha256 -C SHA256 *.tgz) || fail catalogue-sums
[ -z "${DRYRUN:-}" ] || { set +x; echo "MKIMG-TMPLX: dry run ok (agent ${A##*/}, gui ${G##*/})"; exit 0; }
rm -f $I; cp $B $I || fail copy
vnconfig $V $I || fail vnconfig
mount /dev/${V}a $M || fail mount
# the X sets, as an installed system has them
for s in xbase xfont xserv xshare; do tar -xzphf $IN/${s}80.tgz -C $M || fail x-$s; done
# fontconfig's conf.d links from the base's own xetc (sysmerge's copy)
for l in $(tar tzf $M/var/sysmerge/xetc.tgz | grep '^\./etc/fonts/conf\.d/.*\.conf$'); do
	[ -e $M/${l#./} ] || (cd $M/ && tar xzpf var/sysmerge/xetc.tgz "$l") || fail "fontconf-$l"
done
[ -e $M/etc/fonts/conf.d/60-latin.conf ] || fail fontconf
chroot $M /usr/bin/env PATH=/usr/X11R6/bin:/usr/bin:/bin /usr/X11R6/bin/fc-cache -s > /dev/null 2>&1
# the packaged agent, kernel and GUI agent, signed, from a copy of the catalogue
rm -rf $M/tmp/qrepo; mkdir -p $M/tmp/qrepo $M/tmp/qadopt; cp $REPO/*.tgz $REPO/SHA256* $M/tmp/qrepo/ 2>/dev/null; ls $M/tmp/qrepo/*.tgz >/dev/null || fail repo-copy
tar xzf $A -C $M/tmp/qadopt sbin/qubes-adopt || fail adopt-from-agent-tgz
chroot $M /usr/bin/env PKG_PATH=file:///tmp/qrepo/ /bin/ksh /tmp/qadopt/sbin/qubes-adopt /tmp/qrepo/${A##*/} -D unsigned || fail adopt-agent
chroot $M /usr/bin/env PKG_PATH=file:///tmp/qrepo/ /bin/ksh /usr/local/sbin/qubes-adopt /tmp/qrepo/${G##*/} -D unsigned || fail adopt-gui
rm -rf $M/tmp/qrepo $M/tmp/qadopt
chroot $M /usr/sbin/pkg_info -q | grep -q "^${G##*/}" || chroot $M /usr/sbin/pkg_info -q | grep -q "^$(basename ${G%.tgz})" || fail gui-not-registered
echo $TAG > $M/etc/qubes-tmplx-tag
# release 2 (tester drop 2): the kernel the package installed (KSHA, the sha256 of the release bsd.xen)
[ "$(sha256 -q $M/bsd.xen)" = "${KSHA:?KSHA}" ] || fail "kernel-$(sha256 -q $M/bsd.xen | cut -c1-8)"
# drop 2 ships no package repository of its own: the agent's sample /etc/qubes/pkg-repo.conf stays off (url empty)
[ "$(grep -c '^url=' $M/etc/qubes/pkg-repo.conf)" = 1 ] && grep -q '^url=$' $M/etc/qubes/pkg-repo.conf || fail pkg-repo-url-set
# tester bug (drop 1): pkg_add -u typed in the template went direct (no netvm) and failed; only the agent's update
# runner set the updates proxy. Login shells in a TEMPLATE now get the proxy too (app qubes have a netvm).
grep -q "^# qubes-updates-proxy (release 2)" $M/etc/profile 2>/dev/null || printf '%s\n' \
  "# qubes-updates-proxy (release 2): in a template, pkg_add and ftp reach the mirrors through the Qubes updates proxy" \
  'if [ "$(/usr/local/bin/qubesdb-read /qubes-vm-type 2>/dev/null)" = TemplateVM ]; then' \
  '	http_proxy=http://127.0.0.1:8082; https_proxy=http://127.0.0.1:8082; export http_proxy https_proxy' \
  'fi' >> $M/etc/profile
[ "$(grep -c '127.0.0.1:8082' $M/etc/profile)" = 1 ] || fail profile-proxy
ls $M/etc/signify/*-pkg.pub | sed "s|$M||"
# release: lab leftovers of the base out (the lab AI exec service, adopt's backups of replaced base files, a lab key)
rm -f $M/etc/qubes-rpc/ai.Exec; for k in $M/etc/signify/*.pub; do case ${k##*/} in openbsd-*) ;; *) rm -f "$k" ;; esac; done; rm -rf $M/usr/local/libexec/ai-exec $M/var/backups/qubes-adopt-*
for f in $M/var/log/*; do [ -f "$f" ] && : > "$f"; done
# release: lab-only text out of two files of the base: tracker ids in comment lines (and in the one log line of
# qubes-xnb-net) and the test machine's name. General patterns; the private build made the same edits line by line.
cleanids() { perl -i -pe 'next unless /^\s*#/ || /^\[ -x \$PA \]/; s/^(\s*#) [a-z]{2}-\d{1,3} \(/$1 (/; s/ \((?:tracker )?[a-z]{2}-\d{1,3}\)//g; s/\([a-z]{2}-\d{1,3}, /(/; s/, [a-z]{2}-\d{1,3};/;/; s/- [a-z]{2}-\d{1,3}: /- /; s/\b[A-Z]\d{3} Q pass/bench pass/; s/\): [a-z]{2}-\d{1,3}, /): /; s/; [a-z]{2}-\d{1,3}\)/)/' $M/$1 || fail "cleanids-$1"; }
cleanids etc/rc.local
# release 2: qubes-xnb-net comes scrubbed in the release agent package, nothing to edit here
set +x
for f in usr/X11R6/bin/Xorg usr/X11R6/bin/xterm usr/X11R6/bin/setxkbmap usr/local/bin/qubes-gui usr/local/libexec/qubes/qubes-keymap usr/local/bin/qubes-icon-sender usr/local/libexec/qubes/qubes-run-xorg; do
	[ -e $M/$f ] || fail missing-$f
	echo "$(sha256 -q $M/$f)  /$f"
done
echo "packages: $(chroot $M /usr/sbin/pkg_info -q | sort | tr '\n' ' ')"
echo "boot kernel $(awk '$1 == "boot" {print $2; exit}' $M/etc/boot.conf 2>/dev/null)"
ls -ld $M/home | sed "s|$M||"
df -h $M | tail -1
# release: leftover scan (lab names, tracker ids, lab keys; printed, not fatal) and zero-fill of the free space
# LEFTOVER_RE: what counts as lab text (the private build listed its own machine and qube names too)
RE=${LEFTOVER_RE:-'-lab-|ai\.Exec|ai-exec|192\.168\.|(^|[^A-Za-z0-9])(sg|dv|ag|bd|rx|sc|sd|ov|rp)-[0-9]{1,3}([^0-9]|$)'}
for d in etc usr/local root home var/db; do [ -d $M/$d ] && find $M/$d -type f -size -4000 | while read -r f; do case "$f" in $M/etc/examples/*|$M/etc/rpki/*|$M/etc/ldap/*|$M/etc/npppd/*|$M/usr/local/lib/python*) continue;; esac; grep -qI . "$f" 2>/dev/null || continue; grep -nE "$RE" "$f" 2>/dev/null | sed "s|^|LEFTOVER ${f#$M}:|"; done; done
dd if=/dev/zero of=$M/ZEROFILL bs=1m 2>/dev/null; rm -f $M/ZEROFILL; sync
# a process the packages' scripts started in the chroot can hold the mount briefly
for i in 1 2 3 4 5 6; do umount $M && break; sleep 5; done
mount | grep -q " on $M " && fail umount
vnconfig -u $V || fail vnconfig-u
echo "raw sha256 $(sha256 -q $I)"
echo "end $(date)"; echo "MKIMG-TMPLX: ok"
