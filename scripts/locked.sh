#!/bin/bash
# Runs a command while holding one lock for the whole Mac, so two whole-suite runs never share the processor.
# Timing tests fail under that load and say nothing true. Usage: scripts/locked.sh swift test
set -uo pipefail
lock="${BEDFORD_LOCK:-/tmp/bedford-suite.lock}"
waited=0
until mkdir "$lock" 2>/dev/null; do
    holder="$(cat "$lock/pid" 2>/dev/null || true)"
    # A holder that died without cleaning up would hold everyone forever.
    if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
        rm -rf "$lock"
        continue
    fi
    sleep 15
    waited=$((waited + 15))
done
echo $$ > "$lock/pid"
trap 'rm -rf "$lock"' EXIT
if [ "$waited" -gt 0 ]; then echo "Waited ${waited}s for the suite lock." >&2; fi
"$@"
