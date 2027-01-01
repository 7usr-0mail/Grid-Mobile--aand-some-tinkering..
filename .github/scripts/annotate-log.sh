#!/usr/bin/env bash
# Turns the error lines (and the last lines) of a build or test log into GitHub
# annotations, so the failure is readable through the API without the raw log.
log="$1"
[ -f "$log" ] || exit 0
{
  grep -E "\[E\]|Expected:|Actual:|Failed assertion|EXCEPTION CAUGHT|FAILURE|went wrong|Execution failed|Could not|Unresolved|Caused by|^e: |\.dart:[0-9]+:[0-9]+: Error|[0-9]{2}:[0-9]{2} \+[0-9]+ -[1-9][0-9]*:" "$log" | head -60
  echo "--- last lines ---"
  tail -25 "$log"
} | while IFS= read -r line; do
  clean=$(printf '%s' "$line" | tr -d '\r' | sed -e 's/%/%25/g')
  echo "::error::${clean:0:900}"
done
exit 0
