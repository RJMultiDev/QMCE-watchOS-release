#!/usr/bin/env bash
# macOS arm64 hosted runners are capacity-throttled for this account right now: jobs sit in the
# queue and GitHub cancels them ("not acquired by Runner of type hosted even after multiple
# attempts"). Keep re-dispatching until we actually reach the compiler and get a real verdict.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
REPO=RJMultiDev/QMCE-watchOS-release
QUEUE_LIMIT=660      # give up on an attempt that has not acquired a runner by now
BUILD_LIMIT=1800     # a real compile of this app should finish well inside 30 min

for attempt in $(seq 1 10); do
  echo "=== attempt $attempt $(date -u +%T) ==="
  gh workflow run build.yml -R "$REPO" -f ref=master -f publish_release=${PUBLISH:-false} || { echo "dispatch failed"; sleep 30; continue; }
  sleep 12
  RUN=$(gh run list -R "$REPO" --workflow build.yml --limit 1 --json databaseId --jq '.[0].databaseId')
  [ -z "$RUN" ] && { sleep 20; continue; }
  echo "run $RUN"

  started=0
  t0=$(date +%s)
  while :; do
    now=$(date +%s); el=$((now - t0))
    line=$(gh api "repos/$REPO/actions/runs/$RUN/jobs" \
      --jq '.jobs[] | select(.name|test("watchOS")) | "\(.status) \(.conclusion // "-") \([.steps[]? | select(.conclusion != null)] | length)"' 2>/dev/null)
    [ -z "$line" ] && line="queued - 0"
    set -- $line
    st=$1; cc=$2; nsteps=$3
    if [ "$nsteps" -gt 0 ] 2>/dev/null; then started=1; fi

    case "$st" in
      completed)
        echo "WATCHOS CONCLUSION: $cc (attempt $attempt)"
        if [ "$cc" != "cancelled" ]; then
          echo "$cc" > /tmp/qmce-watchos-verdict.txt
          echo "REAL VERDICT REACHED"; exit 0
        fi
        echo "cancelled again; redispatch"; break
        ;;
      *)
        if [ "$started" -eq 0 ] && [ "$el" -gt "$QUEUE_LIMIT" ]; then
          echo "no runner after ${el}s -> cancel"
          gh run cancel "$RUN" -R "$REPO" --confidence > /dev/null 2>&1
          break
        fi
        if [ "$started" -eq 1 ] && [ "$el" -gt "$BUILD_LIMIT" ]; then
          echo "compile exceeded ${BUILD_LIMIT}s -> cancel"
          gh run cancel "$RUN" -R "$REPO" --confidence > /dev/null 2>&1
          break
        fi
        sleep 20
        ;;
    esac
  done
  sleep 45
done
echo "EXHAUSTED retries without a real verdict"; exit 1
