#!/usr/bin/env bash
set -euo pipefail
export INPUT_MODE=check INPUT_TOKEN='' INPUT_BASE=main
export GITHUB_OUTPUT="$RUNNER_TEMP/vendor-report-output"
export GITHUB_STEP_SUMMARY="$RUNNER_TEMP/vendor-report-summary"
export INPUT_CONFIG=test VENDOR_CONFIG=personal DEFAULT_VENDOR_CONFIG=personal VENDOR_STATE_DIR=personal
vendor() {
    [[ $INIT_CWD == test && -z ${VENDOR_CONFIG+x} && -z ${DEFAULT_VENDOR_CONFIG+x} ]] || return 2
    [[ $VENDOR_STATE_DIR != personal && -d $VENDOR_STATE_DIR ]] || return 2
    echo "$REPORT"
    return "${STATUS:-0}"
}
export -f vendor
export REPORT='{"changes":[{"name":"tool"}]}'
>"$GITHUB_OUTPUT"
bash scripts/run.sh
grep -Fqx 'updates=[{"name":"tool"}]' "$GITHUB_OUTPUT"
export REPORT='{"changes":[{"name":"tool"}],"error":"update failed"}' STATUS=1
>"$GITHUB_OUTPUT"
if bash scripts/run.sh; then exit 1; fi
test ! -s "$GITHUB_OUTPUT"
export INPUT_MODE=bump INPUT_NAMES=tool
if bash scripts/run.sh; then exit 1; fi
test ! -s "$GITHUB_OUTPUT"
