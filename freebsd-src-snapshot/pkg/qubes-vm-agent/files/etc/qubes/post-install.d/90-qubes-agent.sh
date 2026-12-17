#!/bin/sh
# Send the requested features to dom0 (2026-12); as upstream v4.3.48 post-install.d/90-qubes-core-agent.sh.
/opt/qubes/bin/qvm-features-request --commit
