# Private workloads: names public, contents private, one root

The cluster runs the public observability platform and a growing set of private apps (`calculator` today) under one Argo CD instance. This public repo names each private workload, with its app name, namespace and repo URL, in `workloads/<name>/app.yaml`. It never holds the workload's manifests, config values, image references or secrets. Those live in the workload's own private repo under `HenryHomelab`, with secrets SOPS-encrypted there and decrypted by KSOPS in `argocd-repo-server`. A single `root-app` reconciles `root/`, and the `workloads` ApplicationSet turns each `workloads/*/app.yaml` into an Application in the `workloads` AppProject. Argo CD reads the private repos through one GitHub App credential template for the org.

We accepted that workload names are public. A repo URL or namespace name tells an outsider little, because private repos return 404 to them, and `calculator` was already in this repo's public history. In return there is one root, no bootstrap-time stub manifests, and adding a workload is one folder plus one line in the project's destinations.

## Considered options

- Dual root (`root-app` here plus `root-app-private` in a separate private GitOps repo, with nothing private named in this repo). We designed this first and dropped it. It needed a second root bootstrapped from heredocs in `bootstrap.sh`, and re-running bootstrap reset the private AppProject. It also didn't give the isolation it claimed: both roots had to write Applications into `argocd`, so either repo could create or edit any AppProject.
- Putting private workloads in `platform/`. The platform ApplicationSet only renders Helm charts or manifests stored in this repo, and it prunes from the first sync, which is unsafe when adopting a live StatefulSet with PVCs.
- Per-repo SSH deploy keys. Each workload would need its own key, and the keys never expire. The GitHub App gives one credential with short-lived installation tokens, limited to Contents: read-only on the repos it is installed on.

## Consequences

- The out-of-band bootstrap secrets are the `sops-age` key and the GitHub App `repo-creds` Secret. Losing the age key makes every encrypted secret unrecoverable, so it is backed up outside the cluster.
- Anyone who can push to this repo or to a workload repo can run code in `argocd-repo-server`, because Kustomize exec plugins are enabled for KSOPS. That process holds the age key and the repo credentials. AppProject allowlists only limit what gets deployed. They don't limit what a malicious kustomization can read.
- On a cluster without the GitHub App Secret, platform apps sync and every workload Application fails to fetch its repo.
- Workloads start with `prune: false`. A workload that is already running also starts with `autoSync: false`, so its first sync is a manual one after `argocd app diff`.
