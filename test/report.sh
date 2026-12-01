#!/usr/bin/env bash
set -euo pipefail
export INPUT_MODE=check INPUT_TOKEN='' INPUT_BASE=main
export GITHUB_OUTPUT="$RUNNER_TEMP/vendor-report-output"
export GITHUB_STEP_SUMMARY="$RUNNER_TEMP/vendor-report-summary"
vendor() { echo "$REPORT"; return "${STATUS:-0}"; }
export -f vendor
for REPORT in '[{"name":"tool"}]' '{"changes":[{"name":"tool"}]}'; do
    export REPORT
    >"$GITHUB_OUTPUT"
    bash scripts/run.sh
    grep -Fqx 'updates=[{"name":"tool"}]' "$GITHUB_OUTPUT"
done
export REPORT='{"changes":[{"name":"tool"}],"error":"update failed"}' STATUS=1
>"$GITHUB_OUTPUT"
if bash scripts/run.sh; then exit 1; fi
test ! -s "$GITHUB_OUTPUT"
