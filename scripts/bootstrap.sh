#!/usr/bin/env bash
# bootstrap.sh - local kind cluster with metrics-server and Argo CD, then hand the app to GitOps.
# Needs docker, kind and kubectl. Safe to run again.
#   REVISION=<branch|tag|sha> ./scripts/bootstrap.sh   # deploy something other than main
set -euo pipefail

ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.7}"
METRICS_SERVER_VERSION="${METRICS_SERVER_VERSION:-v0.9.2}"
CLUSTER="${CLUSTER:-gitops}"
REVISION="${REVISION:-main}"

cd "$(dirname "$0")/.."

for cmd in docker kind kubectl; do
  command -v "$cmd" > /dev/null || { echo "missing: $cmd" >&2; exit 1; }
done

if ! grep -qx "$CLUSTER" <<< "$(kind get clusters 2> /dev/null)"; then
  echo "==> kind cluster '$CLUSTER'"
  kind create cluster --config kind-cluster.yaml --name "$CLUSTER"
fi

echo "==> metrics-server ${METRICS_SERVER_VERSION} (the production HPA needs CPU metrics)"
kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSION}/components.yaml"
# kind's kubelets use self-signed certificates; add the flag only once
args=$(kubectl -n kube-system get deployment metrics-server -o jsonpath='{.spec.template.spec.containers[0].args}')
if ! grep -q kubelet-insecure-tls <<< "$args"; then
  kubectl -n kube-system patch deployment metrics-server --type=json \
    -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
fi

echo "==> Argo CD ${ARGOCD_VERSION}"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
for d in argocd-server argocd-repo-server argocd-applicationset-controller; do
  kubectl -n argocd rollout status "deployment/$d" --timeout=300s
done
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

echo "==> GitOps: project and ApplicationSet (revision: ${REVISION})"
kubectl apply -f argocd/project.yaml
sed "s|targetRevision: main|targetRevision: ${REVISION}|" argocd/applicationset.yaml | kubectl apply -f -

cat <<MSG

Done. Argo CD now deploys staging from this repo. Production waits for ./scripts/promote.sh.

  kubectl -n argocd get applications -w
  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
  kubectl -n argocd port-forward svc/argocd-server 8443:443    # https://localhost:8443, user: admin
MSG
