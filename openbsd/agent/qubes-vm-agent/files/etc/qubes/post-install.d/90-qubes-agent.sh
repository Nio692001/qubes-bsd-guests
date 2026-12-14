#!/bin/sh
# Send the requested features to dom0 (LAB); as upstream v4.3.48 post-install.d/90-qubes-core-agent.sh.
/usr/local/bin/qvm-features-request --commit
