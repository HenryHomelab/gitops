# Future Enhancements / Backlog

Ideas and follow-up improvements to implement after the initial platform demo is running.

## Automated Chart & Argo CD Upgrades (Renovate + CI)

Keep Argo CD (`apps/argocd.yaml`) and all Helm components (`platform/*/app.yaml`) up to date automatically via PRs instead of manual version checks.

### Plan
1. Install the [Renovate GitHub App](https://github.com/apps/renovate) on `henrypham67/homelab-gitops`.
2. Add a GitHub Actions validation workflow (`.github/workflows/validate.yaml`) that runs `helm template` and `kubeconform -strict` on PRs.
3. Add `renovate.json` at repo root:
   - Built-in `argocd` manager tracks `apps/argocd.yaml` (`argo/argo-cd` chart).
   - `customManagers` regex tracks `platform/*/app.yaml` (`repoURL`, `chart`, `targetRevision`).
   - Auto-merge `patch` bumps once CI passes; require manual review for `minor`/`major` bumps.
4. Once a PR merges to `main`, self-managed Argo CD automatically rolls out the upgrade.

### Starter `renovate.json`

```json
{
  "$schema": "https://docs.renovatebot.com/renovate-schema.json",
  "extends": ["config:recommended"],
  "argocd": {
    "managerFilePatterns": ["/^apps/.*\\.ya?ml$/"]
  },
  "customManagers": [
    {
      "customType": "regex",
      "managerFilePatterns": ["/^platform/[^/]+/app\\.ya?ml$/"],
      "matchStrings": [
        "repoURL:\\s*(?<registryUrl>\\S+)\\s*\\n\\s*chart:\\s*(?<depName>\\S+)\\s*\\n\\s*targetRevision:\\s*[\"']?(?<currentValue>[^\"'\\s]+)[\"']?"
      ],
      "datasourceTemplate": "helm"
    }
  ],
  "packageRules": [
    {
      "matchUpdateTypes": ["patch"],
      "automerge": true
    }
  ]
}
```
