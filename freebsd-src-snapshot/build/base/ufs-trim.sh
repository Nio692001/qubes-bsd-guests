#!/bin/sh
# ufs-trim.sh DEV... (2026-12-13, series 0012): sets the UFS TRIM flag on unmounted UFS partitions of an image being built
# (the root partition from mdconfig, before it is mounted). A kernel without 0012, or a disk without discard, only prints a
# mount-time warning and does no TRIM. Prints UFS-TRIM OK when every partition shows "trim: (-t) enabled".
[ "$#" -gt 0 ] || { echo "UFS-TRIM FAIL no devices"; exit 1; }
f=0
for d in "$@"; do
  tunefs -t enable "$d" >/dev/null 2>&1
  tunefs -p "$d" 2>&1 | grep -q 'trim.*enabled' && echo "trim on $d" || { echo "trim NOT on $d"; f=1; }
done
[ $f = 0 ] && echo "UFS-TRIM OK $*"; exit $f
