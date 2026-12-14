# Argo CD Bootstrap

One-time bootstrap for Argo CD on the homelab k3s cluster (`~/.kube/homelab.yaml`). Once bootstrapped, [root-app.yaml](root-app.yaml) reconciles `apps/`, which contains:

- [apps/project-platform.yaml](../apps/project-platform.yaml) — dedicated `platform` `AppProject` scoped to planned namespaces.
- [apps/argocd.yaml](../apps/argocd.yaml) — self-managed Argo CD (`prune: false`).
- [apps/platform-helm-appset.yaml](../apps/platform-helm-appset.yaml) — Git File `ApplicationSet` auto-discovering Helm services via `platform/*/app.yaml` + `values.yaml`.
- [apps/platform-manifests-appset.yaml](../apps/platform-manifests-appset.yaml) — Git File `ApplicationSet` auto-discovering plain/Kustomize services via `platform/*/manifests-app.yaml` + `manifests/`.

See [platform/README.md](../platform/README.md) for how to add new services without writing full `Application` manifests.

## Design Summary

- **Chart**: `argo/argo-cd` pinned to `10.20.9` (Argo CD `v3.6.6`).
- **Placement**: All pods and hook jobs are pinned to `acer-homelab` via `global.nodeSelector` so the `pi` node is never starved.
- **Runtime profile**: Single-replica lean setup (`dex`, `notifications`, `redis-ha`, and `ingress` disabled; `applicationSet` enabled; `server.insecure: true` for clean `kubectl port-forward`).
- **Scoping**: Dedicated `platform` `AppProject` ([apps/project-platform.yaml](../apps/project-platform.yaml)) scoped only to planned platform namespaces, leaving `calculator` and `kube-system` untouched.
- **Sync policy**: `selfHeal: true`, `prune: false` on both `root-app` and `argocd` to prevent accidental cascade deletions.

## Prerequisites

- `kubectl` and `helm` installed locally.
- Cluster kubeconfig at `~/.kube/homelab.yaml` (or set `KUBECONFIG`).
- This repository pushed to `https://github.com/henrypham67/homelab-gitops.git` (`main` branch).

## Run Bootstrap

```bash
./bootstrap/bootstrap.sh
```

## Verify & Access UI

```bash
# 1. Confirm pods are running on acer-homelab
KUBECONFIG=~/.kube/homelab.yaml kubectl get pods -n argocd -o wide

# 2. Confirm root-app and argocd Applications are Synced and Healthy
KUBECONFIG=~/.kube/homelab.yaml kubectl get applications -n argocd

# 3. Retrieve initial admin password (username: admin)
KUBECONFIG=~/.kube/homelab.yaml kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo

# 4. Port-forward the UI to http://localhost:8080
KUBECONFIG=~/.kube/homelab.yaml kubectl -n argocd port-forward svc/argocd-server 8080:80
```

## Rollback / Recovery

- **Revert config changes**: `git revert` the commit on `main` and let Argo CD self-heal, or run `helm rollback argocd <revision> -n argocd` for emergency recovery.
- **CRD safety**: `crds.keep: true` ensures Argo CD CRDs (and existing `Application` resources) are not deleted if the Helm release is uninstalled.
- **Manual prune**: Because `prune: false` is set on `root-app` and `argocd`, removing an app requires syncing with `--prune` (`argocd app sync root-app --prune`) or deleting the child `Application` explicitly.
