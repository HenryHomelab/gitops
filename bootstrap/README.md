# Argo CD Bootstrap

One-time bootstrap for Argo CD on the homelab k3s cluster (`~/.kube/homelab.yaml`). Once bootstrapped, `root-app` reconciles `root/`, the top of the app-of-apps tree (Argo CD's own configuration, not workloads), which contains:

- [root/root-app.yaml](../root/root-app.yaml) — the root `Application` itself. It watches `root/`, so it manages itself after the first `kubectl apply`.
- [root/project-default.yaml](../root/project-default.yaml) — locks down Argo CD's built-in `default` `AppProject` (no repos, no destinations, no resource kinds), so only `platform` and `workloads` can deploy.
- [root/project-platform.yaml](../root/project-platform.yaml) — dedicated `platform` `AppProject` scoped to planned namespaces.
- [root/argocd.yaml](../root/argocd.yaml) — self-managed Argo CD (`prune: false`).
- [root/platform-appset.yaml](../root/platform-appset.yaml) — Git File `ApplicationSet` that turns each `platform/<component>/app.yaml` into one `Application` (Helm chart, extra manifests, or both).
- [root/project-workloads.yaml](../root/project-workloads.yaml) — `workloads` `AppProject` for private apps, scoped to their namespaces and to repos under `HenryHomelab`.
- [root/workloads-appset.yaml](../root/workloads-appset.yaml) — Git File `ApplicationSet` that turns each `workloads/<name>/app.yaml` into one `Application` pointing at that workload's private repo.

See [platform/README.md](../platform/README.md) and [workloads/README.md](../workloads/README.md) for how to add services without writing full `Application` manifests.

## Design Summary

- **Chart**: `argo/argo-cd` pinned to `10.20.9` (Argo CD `v3.6.6`).
- **Placement**: All pods and hook jobs are pinned to `acer-homelab` via `global.nodeSelector` so the `pi` node is never starved.
- **Runtime profile**: Single-replica lean setup (`dex`, `notifications`, `redis-ha`, and `ingress` disabled; `applicationSet` enabled; `server.insecure: true` for clean `kubectl port-forward`).
- **Scoping**: Two `AppProject`s. `platform` ([root/project-platform.yaml](../root/project-platform.yaml)) covers the planned platform namespaces. `workloads` ([root/project-workloads.yaml](../root/project-workloads.yaml)) covers private apps, whose names are public here and whose contents stay in their private repos (see [ADR-0001](../docs/adr/0001-public-private-gitops-boundary.md)).
- **Secret decryption**: KSOPS (`viaductoss/ksops:v4.5.1`) is installed into `argocd-repo-server` by an initContainer running `ksops install`. The `sops-age` Secret mount is `optional: true`, so a cluster without the key still boots.
- **Private repo access**: One GitHub App credential template (`repo-creds`) covers every repo under `https://github.com/HenryHomelab`. Installation tokens are short-lived, and the App only needs Contents: read-only.
- **Sync policy**: `selfHeal: true`, `prune: false` on both `root-app` and `argocd` to prevent accidental cascade deletions.

## Prerequisites

- `kubectl` and `helm` installed locally.
- Cluster kubeconfig at `~/.kube/homelab.yaml` (or set `KUBECONFIG`).
- This repository pushed to `https://github.com/HenryHomelab/gitops.git` (`main` branch).

## Run Bootstrap

### Public Platform Only

```bash
./bootstrap/bootstrap.sh
```

Without the secrets below, platform apps sync and anything under `workloads/` fails to fetch its repo.

### With Private Workloads and KSOPS

Pass the two out-of-band bootstrap secrets as environment variables. They are never committed to this repository.

```bash
AGE_KEY_FILE=~/.config/sops/age/homelab-cluster.txt \
GITHUB_APP_ID=<app id> \
GITHUB_APP_INSTALLATION_ID=<installation id> \
GITHUB_APP_PRIVATE_KEY_FILE=~/.config/homelab/argocd-github-app.pem \
./bootstrap/bootstrap.sh
```

- **Age key**: use one generated for this cluster only (`age-keygen -o ~/.config/sops/age/homelab-cluster.txt`), not your personal `keys.txt`. Argo CD's repo-server can read this key. Back it up in your password manager, because losing it makes every encrypted secret unrecoverable.
- **GitHub App**: create it once in the `HenryHomelab` org (Settings → Developer settings → GitHub Apps → New).
  - Uncheck *Webhook → Active*.
  - Under repository permissions, set **Contents: Read-only** (Metadata: read-only is added automatically) and nothing else.
  - Install it on the org with **Only select repositories**. Pick the workload repos and also `gitops`. The credential matches every URL under `https://github.com/HenryHomelab`, this public repo included, so Argo CD fetches `gitops` with the App's token too.
  - Generate a private key (`.pem`). The App ID is on the App's settings page, and the installation ID is the number at the end of the installation's URL.
  - Private keys can only be created and rotated in the GitHub UI.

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
