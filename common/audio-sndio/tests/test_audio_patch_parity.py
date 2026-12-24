#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Parity and hardening tests for Qubes BSD sndio audio files (T-049, T-050)."""
import pathlib
import sys


def extract_sio_qubes_from_patch(patch_path: pathlib.Path) -> bytes:
    lines = patch_path.read_text(encoding="utf-8").splitlines(keepends=True)
    out = []
    in_file = False
    in_hunk = False
    for line in lines:
        if line.startswith("diff --git "):
            if in_file:
                break
            if line == "diff --git a/libsndio/sio_qubes.c b/libsndio/sio_qubes.c\n":
                in_file = True
                continue
        if in_file:
            if line.startswith("@@ "):
                in_hunk = True
                continue
            if in_hunk:
                if not line.startswith("+"):
                    raise AssertionError(f"Unexpected non-added line in new-file hunk: {line!r}")
                out.append(line[1:])
    if not out:
        raise AssertionError(f"Could not find libsndio/sio_qubes.c in {patch_path}")
    return "".join(out).encode("utf-8")


def main() -> int:
    repo = pathlib.Path(__file__).resolve().parents[3]
    common_c = repo / "common/audio-sndio/libsndio/sio_qubes.c"
    fbsd_c = repo / "freebsd-src-snapshot/guest/audio/libsndio/sio_qubes.c"
    common_p = repo / "common/audio-sndio/sndio-qubes-device.patch"
    fbsd_p = repo / "freebsd-src-snapshot/guest/audio/sndio-qubes-device.patch"

    c_bytes = common_c.read_bytes()
    assert fbsd_c.read_bytes() == c_bytes, "common and FreeBSD sio_qubes.c differ"
    assert common_p.read_bytes() == fbsd_p.read_bytes(), "common and FreeBSD patches differ"

    for p in (common_p, fbsd_p):
        embedded = extract_sio_qubes_from_patch(p)
        assert embedded == c_bytes, (
            f"Embedded sio_qubes.c in {p} ({len(embedded)} bytes) != "
            f"standalone ({len(c_bytes)} bytes)"
        )

    no_root_files = [
        repo / "common/audio-sndio/build-audio-openbsd.sh",
        repo / "common/audio-sndio/README.md",
        repo / "freebsd-src-snapshot/guest/audio/README.md",
    ]
    for f in no_root_files:
        text = f.read_text(encoding="utf-8")
        assert "--privsep-user=root" not in text, f"--privsep-user=root still present in {f}"

    print(
        f"PASS audio patch parity ({len(c_bytes)} bytes matched across both patches "
        f"and standalone sio_qubes.c; --privsep-user=root absent)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
