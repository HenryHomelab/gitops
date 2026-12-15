# Workloads (`workloads/`)

Private homelab apps. Each one is named here, and its contents live in its own private repo under [HenryHomelab](https://github.com/HenryHomelab). That covers manifests, config, image references and SOPS-encrypted secrets. The reasoning is in [ADR-0001](../docs/adr/0001-public-private-gitops-boundary.md).

[root/workloads-appset.yaml](../root/workloads-appset.yaml) turns each `workloads/<name>/app.yaml` into one Argo CD `Application` in the `workloads` `AppProject`.

## Add a workload

1. In the workload's repo, put a Kustomize directory (for example `deploy/k8s/`) that renders everything the app needs, including its `Namespace`.
2. Make sure the GitHub App is installed on that repo. If the App is limited to selected repositories, add this one in the org's GitHub App settings.
3. Add the namespace to `spec.destinations` in [root/project-workloads.yaml](../root/project-workloads.yaml).
4. Create `workloads/<name>/app.yaml`:

```yaml
name: calculator
namespace: calculator
repoURL: https://github.com/HenryHomelab/calculator.git
repoPath: deploy/k8s
prune: false
```

| Key | Required | Meaning |
|---|---|---|
| `name` | yes | `Application` name |
| `namespace` | yes | Destination namespace (must be listed in the `workloads` project) |
| `repoURL` | yes | HTTPS URL of the workload repo (the GitHub App credential only matches HTTPS) |
| `repoPath` | yes | Directory in that repo to render. It isn't called `path`, because the generator already uses `path` |
| `targetRevision` | no | Branch, tag or commit. Defaults to `main` |
| `autoSync` | no | Defaults to `true`. With `false`, the Application is created but only syncs when you run `argocd app sync <name>` |
| `prune` | no | Defaults to `false`. Set it to `true` only after `argocd app diff <name>` is clean |

## Adopting a workload that is already running

Start with `autoSync: false` and `prune: false`. Argo CD creates the Application but changes nothing until you sync it by hand.

1. Run `argocd app diff <name>` and read every change. Argo CD will apply them all on the first sync.
2. Run `argocd app sync <name>`, then set `autoSync: true`.
3. In the workload repo, annotate PVCs and statically provisioned PersistentVolumes with `argocd.argoproj.io/sync-options: Prune=false,Delete=false`, so a later rename or `argocd app delete` can't remove them.
4. Then set `prune: true` if you want Argo CD to delete resources that are removed from Git.
