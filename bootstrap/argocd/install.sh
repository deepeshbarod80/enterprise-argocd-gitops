#!/usr/bin/env bash
# Bootstrap the Argo CD hub on sys-dev and register the root ApplicationSet.
# Prerequisites: kubectl + helm + a kubeconfig context for sys-dev.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RELEASE="${ARGOCD_RELEASE:-argocd}"
NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.12}"
HUB_CONTEXT="${HUB_CONTEXT:-sys-dev}"

if ! kubectl config get-contexts "$HUB_CONTEXT" >/dev/null 2>&1; then
  echo "ERROR: kubeconfig context '$HUB_CONTEXT' not found. Set HUB_CONTEXT or create the context." >&2
  exit 1
fi

if grep -Rq 'REPLACE_' "$REPO_ROOT/bootstrap/argocd/values.yaml" "$REPO_ROOT/bootstrap/argocd/projects.yaml" "$REPO_ROOT/bootstrap/root-appset.yaml"; then
  echo "WARNING: bootstrap files still contain REPLACE_ placeholders. Edit them before production use." >&2
fi

echo "==> Creating namespace ${NAMESPACE}"
kubectl --context "$HUB_CONTEXT" create namespace "$NAMESPACE" --dry-run=client -o yaml \
  | kubectl --context "$HUB_CONTEXT" apply -f -

echo "==> Applying AppProjects"
kubectl --context "$HUB_CONTEXT" apply -f "$REPO_ROOT/bootstrap/argocd/projects.yaml"

echo "==> Installing argo-cd chart ${CHART_VERSION}"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo update argo >/dev/null
helm upgrade --install "$RELEASE" argo/argo-cd \
  --kube-context "$HUB_CONTEXT" \
  --namespace "$NAMESPACE" \
  --version "$CHART_VERSION" \
  -f "$REPO_ROOT/bootstrap/argocd/values.yaml" \
  --wait --timeout 15m

echo "==> Applying root ApplicationSet"
kubectl --context "$HUB_CONTEXT" apply -f "$REPO_ROOT/bootstrap/root-appset.yaml"

cat <<EOF
Argo CD hub bootstrap complete.

Next steps:
  1. Register the remote spoke clusters:
       HUB_CONTEXT=${HUB_CONTEXT} ./bootstrap/register-clusters.sh
  2. Create the AWS Secrets Manager secrets documented in
       docs/secrets-aws-secrets-manager.md
  3. Forward the UI locally until an internal ALB/Ingress is configured:
       kubectl --context ${HUB_CONTEXT} -n ${NAMESPACE} port-forward svc/argocd-server 8080:80
     Then open http://localhost:8080 and log in through AWS IAM Identity Center.
EOF
