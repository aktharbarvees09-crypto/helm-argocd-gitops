# helm-argocd-gitops

[![CI](https://github.com/aktharbarvees09-crypto/helm-argocd-gitops/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/helm-argocd-gitops/actions/workflows/ci.yml)

GitOps on Kubernetes: a Helm chart with separate staging and production settings, deployed by Argo CD from this repository. Staging follows `main` automatically and heals itself; production only changes when someone promotes it.

```mermaid
flowchart LR
    dev([git push to main]) --> repo[(This repo)]
    repo --> appset[Argo CD ApplicationSet]
    appset --> stg[cloud-ops-app-staging<br/>auto-sync + self-heal]
    appset --> prod[cloud-ops-app-production<br/>manual sync]
    stg --> nsstg[namespace cloud-ops-staging<br/>1 replica]
    prod -- promote.sh --> nsprod[namespace cloud-ops-production<br/>3-6 replicas, HPA, PDB]
```

## What's inside

| Path | What it is |
|---|---|
| [`charts/cloud-ops-app`](charts/cloud-ops-app) | Helm chart for a small Nginx web service (non-root image) |
| [`environments/`](environments) | Per-environment values: staging (1 replica) and production (HPA 3-6 replicas, PDB, more memory) |
| [`argocd/project.yaml`](argocd/project.yaml) | AppProject: only this repo, only the two namespaces, only the resource kinds the chart uses |
| [`argocd/applicationset.yaml`](argocd/applicationset.yaml) | One Application per environment from a single template |
| [`scripts/`](scripts) | `bootstrap.sh` (kind + metrics-server + Argo CD), `promote.sh`, `wait-app.sh` |

### The chart

- **Security:** runs as a non-root user with a read-only root filesystem, no privilege escalation, every Linux capability dropped and the default seccomp profile. It passes the *restricted* Pod Security Standard, which Argo CD enforces on both namespaces. The pod gets no Kubernetes API token.
- **Availability:** readiness and liveness probes, rolling updates with `maxUnavailable: 0`, pods spread across nodes, and a PodDisruptionBudget in production.
- **Scaling:** HPA on CPU in production. There is no CPU limit on purpose, because limits throttle the app even when the node has spare CPU; there is a memory limit.
- **Network:** a NetworkPolicy lets only pods in the same namespace reach the app, and lets the app talk only to DNS.
- **Guard rails:** `values.schema.json` rejects bad values (for example `image.tag: latest` or an unknown environment), and the chart refuses a PDB that would block every node drain.
- **Config changes roll the pods:** a checksum of the ConfigMap is in the pod template.
- **`helm test`:** a test pod calls the Service and checks that the page names the right environment.

### The GitOps flow

| | Staging | Production |
|---|---|---|
| Sync | Automatic on every change to `main` | Manual: `./scripts/promote.sh` |
| Drift | Self-heal: manual changes are reverted | Shown as OutOfSync until promoted |
| Deleted resources | Pruned | Pruned on the next promotion |

## Run it locally

Needs Docker, [kind](https://kind.sigs.k8s.io/) and kubectl.

```bash
./scripts/bootstrap.sh                       # 3-node kind cluster, metrics-server, Argo CD, ApplicationSet
kubectl -n argocd get applications -w        # staging goes Synced/Healthy; production stays OutOfSync
./scripts/promote.sh                         # release to production

# Argo CD UI
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
kubectl -n argocd port-forward svc/argocd-server 8443:443   # https://localhost:8443, user admin
```

Argo CD pulls from this repository on GitHub, so a change reaches the cluster only after it is pushed. To deploy a branch: `REVISION=my-branch ./scripts/bootstrap.sh`.

Without Argo CD, the chart works on its own:

```bash
helm install cloud-ops-app charts/cloud-ops-app -n demo --create-namespace -f environments/staging/values.yaml
helm test cloud-ops-app -n demo
```

## Tests

[CI](.github/workflows/ci.yml) runs three jobs on every push:

| Job | What it checks |
|---|---|
| Lint | `yamllint`, `shellcheck`, `helm lint --strict` with each environment's values, `kubeconform` on the rendered chart and on the Argo CD resources, and that the chart rejects `image.tag=latest` and a drain-blocking PDB |
| Helm | Installs both environments on a 3-node kind cluster into namespaces that enforce the restricted Pod Security Standard, then runs `helm test` |
| GitOps | Installs Argo CD and points it at the commit being tested. Then it checks: staging syncs and becomes healthy; production stays OutOfSync; scaling staging by hand is reverted; a deleted Deployment comes back; `promote.sh` brings production up with at least 3 ready replicas; and each environment serves its own page |

## Break it / fix it

| Exercise | Try | Expect |
|---|---|---|
| Drift | `kubectl -n cloud-ops-staging scale deploy cloud-ops-app --replicas=5` | Back to 1 within seconds (self-heal) |
| Something deleted | `kubectl -n cloud-ops-staging delete deploy cloud-ops-app` | Argo CD recreates it |
| Bad release | Set `image.tag` to a tag that does not exist in `environments/staging/values.yaml` and push | New pods stay in `ImagePullBackOff`, old pods keep serving (`maxUnavailable: 0`); revert the commit and Argo CD rolls back |
| Unsafe value | `helm template x charts/cloud-ops-app --set image.tag=latest` | Rejected by the values schema |
| Gated production | Change `environments/production/values.yaml` and push | Production shows OutOfSync until `./scripts/promote.sh` |

kind's built-in network plugin enforces NetworkPolicy, and that is how CI caught a test pod that reused the app's labels: the policy cut it off from the Service. AKS with Cilium (see [azure-terraform-lab](https://github.com/aktharbarvees09-crypto/azure-terraform-lab)) and Calico clusters enforce it too.

## Licence

MIT, see [LICENSE](LICENSE).
