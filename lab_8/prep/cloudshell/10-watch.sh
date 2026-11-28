#!/usr/bin/env bash
# Tasks 2-4: poll the app through the ALB once a second during a release or a task stop.
# Prints time, HTTP code, short hostname and version from /health (the version field
# needs app-patches/apply-footer-version.sh). Works in CloudShell and in Git Bash:
#   ./10-watch.sh <ALB_DNS> | tee watch-$(date +%H%M).log        (Ctrl+C to stop)
set -uo pipefail
ALB_DNS="${1:?usage: 10-watch.sh <alb-dns-name>}"
printf '%-8s  %-4s %-16s %s\n' time code host version
while true; do
    out="$(curl -s -m 3 -w ' %{http_code}' "http://$ALB_DNS/health")"
    code="${out##* }"; body="${out% *}"
    host="$(printf '%s' "$body" | sed -n 's/.*"hostname":"\([^"]*\)".*/\1/p' | cut -d. -f1)"
    ver="$(printf '%s' "$body" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
    printf '%s  %-4s %-16s %s\n' "$(date +%H:%M:%S)" "$code" "${host:--}" "${ver:--}"
    sleep 1
done
