# Contributing

Test reports are the most useful thing right now. Use the "Test report" issue template: say what you ran,
on what hardware, and what differed from a Linux qube.

Code: open an issue first for anything larger than a small fix. Kernel changes go in
`openbsd/kernel-patches/`, one change per patch, against the base named in `openbsd/kernel-patches/SERIES`.
Changes to Qubes sources go in the matching patch series under `common/`, against the pinned upstream commit.
Where a fix belongs upstream, it is reported there too (see docs/upstream.md).
