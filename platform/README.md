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
| `manifests` | no | `true` adds `platform/<component>/manifests/` as an extra source |

Set the chart keys, `manifests: true`, or both. If you set neither, the ApplicationSet fails to generate the `Application` and reports the folder name.

## Helm chart only

1. Allowlist the chart repository under `spec.sourceRepos` in [root/project-platform.yaml](../root/project-platform.yaml).
2. Add `app.yaml` and `values.yaml`:

```yaml
# platform/seaweedfs/app.yaml
name: seaweedfs
namespace: storage
repoURL: https://seaweedfs.github.io/seaweedfs/helm
chart: seaweedfs
targetRevision: 4.0.400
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
