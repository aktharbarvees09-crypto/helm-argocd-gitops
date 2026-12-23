#!/usr/bin/env bash
# wait-app.sh APP [TIMEOUT_SECONDS] - wait until an Argo CD Application is Synced and Healthy.
set -euo pipefail

app="${1:?usage: wait-app.sh APP [TIMEOUT_SECONDS]}"
timeout="${2:-300}"
deadline=$(( $(date +%s) + timeout ))
last=""

while [ "$(date +%s)" -lt "$deadline" ]; do
  status=$(kubectl -n argocd get application "$app" \
    -o jsonpath='{.status.sync.status} {.status.health.status}' 2>/dev/null || true)
  if [ "$status" != "$last" ]; then
    echo "$(date +%T) $app: ${status:-not found yet}"
    last="$status"
  fi
  if [ "$status" = "Synced Healthy" ]; then
    exit 0
  fi
  sleep 5
done

echo "$app did not become Synced and Healthy within ${timeout}s" >&2
kubectl -n argocd get application "$app" -o jsonpath='{.status.conditions}{"\n"}{.status.operationState.message}{"\n"}' >&2 || true
exit 1
