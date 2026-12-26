#!/bin/sh
set -eu
base=$(CDPATH= cd -P "$(dirname "$0")" && pwd)
cli=${BLOODCIRCULATION_BIN:-}
if [ -z "$cli" ]; then
    for path in "$base/../build/bloodcirculation" "$base/../../MacOS/bloodcirculation" "$HOME/.local/bin/bloodcirculation"; do
        if [ -x "$path" ]; then cli=$path; break; fi
    done
fi
exec "${cli:-bloodcirculation}" ctl return-apps-home "$@"
