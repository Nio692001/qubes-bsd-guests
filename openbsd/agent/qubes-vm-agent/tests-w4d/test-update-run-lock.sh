#!/bin/sh
exec env PYTHONDONTWRITEBYTECODE=1 python3 -B "$(dirname "$0")/test-services.py" Services.test_update_lock
