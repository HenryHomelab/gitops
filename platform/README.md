# Platform Components (`platform/`)

Components in this directory are automatically discovered by Argo CD `ApplicationSet`s in `apps/`, so you don't need to write a full `Application` manifest per service.

## Adding a Helm-based Component

1. Allowlist the upstream Helm chart repository in [apps/project-platform.yaml](../apps/project-platform.yaml) under `spec.sourceRepos`.
2. Create `platform/<component>/app.yaml` and `platform/<component>/values.yaml`:

```yaml
# platform/seaweedfs/app.yaml
name: seaweedfs
namespace: storage
repoURL: https://seaweedfs.github.io/seaweedfs/helm
chart: seaweedfs
targetRevision: 4.0.400
```

[apps/platform-helm-appset.yaml](../apps/platform-helm-appset.yaml) will generate a multi-source `Application` using `$values/platform/<component>/values.yaml`.

## Adding a Plain Manifest / Kustomize Component

Create `platform/<component>/manifests-app.yaml` and place your YAML (or `kustomization.yaml`) under `platform/<component>/manifests/`:

```yaml
# platform/demo/manifests-app.yaml
name: demo
namespace: demo
```

[apps/platform-manifests-appset.yaml](../apps/platform-manifests-appset.yaml) will generate an `Application` pointing at `platform/<component>/manifests/`.
