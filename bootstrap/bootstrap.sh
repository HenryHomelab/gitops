#!/usr/bin/env bash
set -euo pipefail

# One-time idempotent bootstrap for Argo CD on the homelab k3s cluster.
# After this runs, Argo CD self-manages via apps/argocd.yaml and watches apps/ via root-app.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ARGOCD_NAMESPACE="argocd"
ARGOCD_RELEASE="argocd"
ARGOCD_CHART_REPO="https://argoproj.github.io/argo-helm"
ARGOCD_CHART_VERSION="$(awk '/chart:[[:space:]]*argo-cd/{f=1; next} f && /targetRevision:/{gsub(/["'\''[:space:]]/, "", $2); print $2; exit}' "${REPO_ROOT}/apps/argocd.yaml")"
TARGET_NODE="acer-homelab"

if [[ -z "${ARGOCD_CHART_VERSION}" ]]; then
  echo "Error: could not read argo-cd targetRevision from apps/argocd.yaml" >&2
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
helm upgrade --install "${ARGOCD_RELEASE}" argo/argo-cd \
  --namespace "${ARGOCD_NAMESPACE}" \
  --create-namespace \
  --version "${ARGOCD_CHART_VERSION}" \
  --values "${REPO_ROOT}/bootstrap/values.yaml" \
  --wait \
  --timeout 5m

echo "==> Applying platform AppProject..."
kubectl apply -f "${REPO_ROOT}/apps/project-platform.yaml"

echo "==> Applying root Application (app-of-apps)..."
kubectl apply -f "${REPO_ROOT}/bootstrap/root-app.yaml"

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
