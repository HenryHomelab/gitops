# Platform Components (`platform/`)

Each folder here is one platform component, and the [`platform` ApplicationSet](../root/platform-appset.yaml) turns each one into one Argo CD `Application`. You don't write `Application` manifests yourself.

```
platform/<component>/
  app.yaml       required: name, namespace, and what to deploy
  values.yaml    Helm values; required when app.yaml sets a chart (can be empty: {})
  manifests/     extra YAML or kustomization.yaml (when app.yaml sets manifests: true)
```

## `app.yaml`

| Key | Required | Meaning |
|---|---|---|
| `name` | yes | `Application` name and Helm release name |
| `namespace` | yes | Destination namespace (must be allowed in [root/project-platform.yaml](../root/project-platform.yaml)) |
| `repoURL`, `chart`, `targetRevision` | for Helm | Upstream chart. Keep these three keys together in this order so the Renovate regex in [docs/backlog.md](../docs/backlog.md) matches. |
| `chartPath` | instead of `chart` | Path to a chart inside the git repo at `repoURL`, for charts not published to a Helm repository. `targetRevision` is then a git tag or branch. |
| `manifests` | no | `true` adds `platform/<component>/manifests/` as an extra source |

Set the chart keys, `manifests: true`, or both. If you set neither, or set both `chart` and `chartPath`, the ApplicationSet fails to generate the `Application` and reports the folder name.

## Helm chart from a git repo

For a chart that only lives inside its project's repo (allowlist the git URL in `sourceRepos` the same way):

```yaml
# platform/local-path-hdd/app.yaml
name: local-path-hdd
namespace: storage
repoURL: https://github.com/rancher/local-path-provisioner.git
chartPath: deploy/chart/local-path-provisioner
targetRevision: v0.0.39
```

The Renovate regex in [docs/backlog.md](../docs/backlog.md) only matches `chart:`, so these need a separate rule (or a manual bump).

## Storage classes

| Class | Disk | Path on acer-homelab | Reclaim | Use for |
|---|---|---|---|---|
| `local-path` (default, k3s-bundled) | NVMe | `/data/k3s/storage` | Delete | hot data: ClickHouse, databases |
| `local-path-hdd` ([local-path-hdd](local-path-hdd/values.yaml)) | HDD | `/hdd/k8s/<namespace>/<pvc>` | Retain | bulk/cold data: SeaweedFS |

`local-path-hdd` only provisions on acer-homelab. A deleted PVC leaves its directory on disk; remove it by hand once you're sure, then delete the `Released` PV.

## Helm chart only

1. Allowlist the chart repository under `spec.sourceRepos` in [root/project-platform.yaml](../root/project-platform.yaml).
2. Add `app.yaml` and `values.yaml`:

```yaml
# platform/seaweedfs/app.yaml
name: seaweedfs
namespace: storage
repoURL: https://seaweedfs.github.io/seaweedfs/helm
chart: seaweedfs
targetRevision: 4.58.0
```

## Helm chart plus extra manifests

Use this for anything the chart doesn't ship, such as SOPS-encrypted Secrets, buckets, dashboards or CRs. Add `manifests: true` and put the files under `manifests/`:

```yaml
# platform/<component>/app.yaml
name: <component>
namespace: <namespace>
repoURL: <chart-repo-url>
chart: <chart>
targetRevision: <version>
manifests: true
```

## Plain manifests or Kustomize only

```yaml
# platform/demo/app.yaml
name: demo
namespace: demo
manifests: true
```
