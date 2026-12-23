#!/usr/bin/env bash
# promote.sh - release to production by syncing its Argo CD Application.
# Production never syncs on its own, so a release is a deliberate, logged action.
set -euo pipefail

APP="cloud-ops-app-production"
cd "$(dirname "$0")"

# A manual sync does not pick up the app's syncOptions (CreateNamespace=true and so on)
# by itself, so pass them along, plus prune so deleted resources are removed.
opts=$(kubectl -n argocd get application "$APP" -o jsonpath='{.spec.syncPolicy.syncOptions}')
[ -n "$opts" ] || opts='[]'
kubectl -n argocd patch application "$APP" --type merge \
  -p "{\"operation\":{\"initiatedBy\":{\"username\":\"promote.sh (${USER:-ci})\"},\"sync\":{\"prune\":true,\"syncOptions\":${opts},\"syncStrategy\":{\"hook\":{}}}}}"
echo "Sync of $APP requested."
./wait-app.sh "$APP" 300
