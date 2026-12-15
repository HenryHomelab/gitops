#!/usr/bin/env bash
set -euo pipefail

# One-time idempotent bootstrap for Argo CD on the homelab k3s cluster.
# After this runs, root-app watches root/ (including itself), and Argo CD self-manages via root/argocd.yaml.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ARGOCD_NAMESPACE="argocd"
ARGOCD_RELEASE="argocd"
ARGOCD_CHART_REPO="https://argoproj.github.io/argo-helm"
ARGOCD_CHART_VERSION="$(awk '/chart:[[:space:]]*argo-cd/{f=1; next} f && /targetRevision:/{gsub(/["'\''[:space:]]/, "", $2); print $2; exit}' "${REPO_ROOT}/root/argocd.yaml")"
TARGET_NODE="acer-homelab"
# Prefix URL for the GitHub App credential template; matches every repo in the org.
GITHUB_ORG_URL="https://github.com/HenryHomelab"

if [[ -z "${ARGOCD_CHART_VERSION}" ]]; then
  echo "Error: could not read argo-cd targetRevision from root/argocd.yaml" >&2
  exit 1
fi

export KUBECONFIG="${KUBECONFIG:-${HOME}/.kube/homelab.yaml}"

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command '$1' not found in PATH" >&2
    exit 1
  fi
}

require_cmd kubectl
require_cmd helm

if [[ ! -f "${KUBECONFIG}" ]]; then
  echo "Error: KUBECONFIG not found at ${KUBECONFIG}" >&2
  exit 1
fi

echo "==> Checking cluster connectivity (${KUBECONFIG})..."
kubectl cluster-info >/dev/null

if ! kubectl get node "${TARGET_NODE}" >/dev/null 2>&1; then
  echo "Error: expected node '${TARGET_NODE}' not found in cluster" >&2
  exit 1
fi

echo "==> Ensuring Argo Helm repository is configured..."
helm repo add argo "${ARGOCD_CHART_REPO}" --force-update >/dev/null
helm repo update argo >/dev/null

echo "==> Installing/upgrading Argo CD (chart ${ARGOCD_CHART_VERSION}) in namespace '${ARGOCD_NAMESPACE}'..."
# Helm 4 uses server-side apply. On a re-run, the self-managed argocd Application (root/argocd.yaml,
# ServerSideApply=true) already owns these fields as field manager "argocd-controller". Both apply the
# same chart and values, so take the fields back instead of failing; Argo CD re-asserts them on next sync.
helm upgrade --install "${ARGOCD_RELEASE}" argo/argo-cd \
  --server-side=true \
  --force-conflicts \
  --namespace "${ARGOCD_NAMESPACE}" \
  --create-namespace \
  --version "${ARGOCD_CHART_VERSION}" \
  --values "${REPO_ROOT}/bootstrap/values.yaml" \
  --wait \
  --timeout 5m

# Bootstrap Secret Floor: the two out-of-band Secrets, both optional, created before root-app
# so the first sync can already read private workload repos and decrypt SOPS secrets.

# Optional secret #1: SOPS age key for KSOPS
if [[ -n "${AGE_KEY_FILE:-}" ]]; then
  if [[ ! -f "${AGE_KEY_FILE}" ]]; then
    echo "Error: AGE_KEY_FILE not found at ${AGE_KEY_FILE}" >&2
    exit 1
  fi
  echo "==> Creating/updating 'sops-age' Secret for KSOPS in namespace '${ARGOCD_NAMESPACE}'..."
  kubectl -n "${ARGOCD_NAMESPACE}" create secret generic sops-age \
    --from-file=keys.txt="${AGE_KEY_FILE}" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

# Optional secret #2: GitHub App credential template for every repo under the org,
# so Argo CD can read private workload repos (see workloads/README.md).
if [[ -n "${GITHUB_APP_ID:-}${GITHUB_APP_INSTALLATION_ID:-}${GITHUB_APP_PRIVATE_KEY_FILE:-}" ]]; then
  if [[ -z "${GITHUB_APP_ID:-}" || -z "${GITHUB_APP_INSTALLATION_ID:-}" || ! -f "${GITHUB_APP_PRIVATE_KEY_FILE:-}" ]]; then
    echo "Error: set all of GITHUB_APP_ID, GITHUB_APP_INSTALLATION_ID and GITHUB_APP_PRIVATE_KEY_FILE (readable .pem), or none" >&2
    exit 1
  fi
  echo "==> Creating/updating GitHub App repo-creds Secret for ${GITHUB_ORG_URL}..."
  kubectl -n "${ARGOCD_NAMESPACE}" create secret generic repo-creds-github-app \
    --from-literal=type=git \
    --from-literal=url="${GITHUB_ORG_URL}" \
    --from-literal=githubAppID="${GITHUB_APP_ID}" \
    --from-literal=githubAppInstallationID="${GITHUB_APP_INSTALLATION_ID}" \
    --from-file=githubAppPrivateKey="${GITHUB_APP_PRIVATE_KEY_FILE}" \
    --dry-run=client -o yaml \
    | kubectl label --local -f - argocd.argoproj.io/secret-type=repo-creds -o yaml \
    | kubectl apply -f -
fi

echo "==> Applying platform AppProject..."
kubectl apply -f "${REPO_ROOT}/root/project-platform.yaml"

echo "==> Applying root Application (app-of-apps; manages itself from root/ after this)..."
kubectl apply -f "${REPO_ROOT}/root/root-app.yaml"

echo ""
echo "Argo CD bootstrap complete."
echo ""
echo "Next steps:"
echo "  1. Check Applications:"
echo "     KUBECONFIG=${KUBECONFIG} kubectl get applications -n ${ARGOCD_NAMESPACE}"
echo "  2. Get initial admin password:"
echo "     KUBECONFIG=${KUBECONFIG} kubectl -n ${ARGOCD_NAMESPACE} get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo"
echo "  3. Port-forward the UI (http://localhost:8080):"
echo "     KUBECONFIG=${KUBECONFIG} kubectl -n ${ARGOCD_NAMESPACE} port-forward svc/argocd-server 8080:80"
