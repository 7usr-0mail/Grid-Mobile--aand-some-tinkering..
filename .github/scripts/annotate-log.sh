#!/usr/bin/env bash
# Turns the error lines of a build or test log into GitHub annotations, so the
# failure is readable through the API without the raw job log.
log="$1"
[ -f "$log" ] || exit 0
grep -E "(^e: |error:|Error:|FAILED|Failed to|Exception|\.dart:[0-9]+:[0-9]+|\[E\])" "$log" \
  | head -80 \
  | while IFS= read -r line; do
      clean=$(printf '%s' "$line" | tr -d '\r' | sed -e 's/%/%25/g')
      echo "::error::${clean:0:900}"
    done
exit 0
