#!/bin/bash
# Proves the real-time bounds (an evaluation stops within 100 ms) one suite at a time, with nothing else on the processor.
# The parallel run skips them, because hundreds of tests share the main actor there. Usage: scripts/timing.sh
set -uo pipefail
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
suites=("ReviewDepthTests" "EngineGameTests" "PracticeGameTests" "EngineProcessTests" "EngineOpponentTests" "LockTests")
status=0
for suite in "${suites[@]}"; do
    BEDFORD_QUIET_RUN=1 "$(dirname "$0")/locked.sh" swift test --no-parallel --filter "$suite" || status=1
done
exit $status
