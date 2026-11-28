#!/usr/bin/env bash
# Lab 8, task 3: show the image tag (APP_VERSION) next to "Served by" and switch the
# lab label to LR8; also return the version from /health, so a terminal loop with curl
# shows which version answered during a release. Works on CRLF and LF files.
#
#   bash apply-footer-version.sh <path-to-app-repo-or-copy>
#
# Footer:  Served by <host> · Version: <short sha> · DB: ... · LR8
# /health: {"status":"ok","db":"ok","hostname":"...","version":"<short sha>"}
# APP_VERSION is baked into the image (Dockerfile ARG/ENV APP_VERSION); without Docker it
# is not set and both show "dev".
set -euo pipefail
ROOT="${1:?usage: apply-footer-version.sh <app-dir>}"
LAYOUT="$ROOT/views/layout.php"
HEALTH="$ROOT/src/controllers/health.php"

if grep -q "config('APP_VERSION'" "$LAYOUT"; then
    echo "footer already patched: $LAYOUT"
else
    sed -i \
        -e "s#Served by <code><?= e(gethostname()) ?></code>#Served by <code><?= e(gethostname()) ?></code> · Version: <code><?= e(config('APP_VERSION', 'dev')) ?></code>#" \
        -e 's#<strong>LR[0-9]*</strong>#<strong>LR8</strong>#' \
        "$LAYOUT"
    grep -q "config('APP_VERSION'" "$LAYOUT" || { echo "footer pattern not found in $LAYOUT" >&2; exit 1; }
    echo "patched: $LAYOUT"
fi

if grep -q "APP_VERSION" "$HEALTH"; then
    echo "health already patched: $HEALTH"
else
    sed -i "s#\$body + \['hostname' => gethostname()\]#\$body + ['hostname' => gethostname(), 'version' => config('APP_VERSION', 'dev')]#" "$HEALTH"
    grep -q "APP_VERSION" "$HEALTH" || { echo "health pattern not found in $HEALTH" >&2; exit 1; }
    echo "patched: $HEALTH"
fi
