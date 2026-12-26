#!/bin/sh
set -eu

# Monthly log rotation for small-py-jobs.
# Intended to run on the 1st of each month (e.g. 2 0 1 * *):
#   - Current month:  run.log (uncompressed)
#   - Previous month: run-YYYY-MM.log (uncompressed)
#   - Older months:   run-YYYY-MM.log.gz (gzip compressed, kept indefinitely)

BASE_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
JOBS="owm2zwerimex motivational_email rain_alert"

CUR_YEAR="$(date +%Y)"
CUR_MONTH="$(date +%m)"
CUR_YM="${CUR_YEAR}-${CUR_MONTH}"
TS="$(date '+%Y-%m-%d %H:%M:%S')"

M_NUM="${CUR_MONTH#0}"
if [ "$M_NUM" -eq 1 ]; then
    PREV_YEAR=$((CUR_YEAR - 1))
    PREV_MONTH="12"
else
    PREV_YEAR="$CUR_YEAR"
    PREV_M_NUM=$((M_NUM - 1))
    if [ "$PREV_M_NUM" -lt 10 ]; then
        PREV_MONTH="0${PREV_M_NUM}"
    else
        PREV_MONTH="${PREV_M_NUM}"
    fi
fi
PREV_YM="${PREV_YEAR}-${PREV_MONTH}"

for job in $JOBS; do
    dir="$BASE_DIR/$job"
    [ -d "$dir" ] || continue

    active_log="$dir/run.log"
    prev_log="$dir/run-${PREV_YM}.log"
    prev_gz="${prev_log}.gz"

    if [ -s "$active_log" ] && [ ! -e "$prev_log" ] && [ ! -e "$prev_gz" ]; then
        mv "$active_log" "$prev_log"
        chmod 0640 "$prev_log"
        : > "$active_log"
        chmod 0640 "$active_log"
        echo "$TS ROTATED $job/run.log -> run-${PREV_YM}.log"
    elif [ -f "$active_log" ]; then
        chmod 0640 "$active_log"
    fi

    for old_log in "$dir"/run-[0-9][0-9][0-9][0-9]-[0-9][0-9].log; do
        [ -f "$old_log" ] || continue
        base="${old_log##*/}"
        ym="${base#run-}"
        ym="${ym%.log}"
        if [ "$ym" != "$CUR_YM" ] && [ "$ym" != "$PREV_YM" ]; then
            gzip -9 "$old_log"
            chmod 0640 "${old_log}.gz"
            echo "$TS COMPRESSED $job/${base}.gz"
        fi
    done
done
