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

# The Argo CD repo-server mounts this secret to decrypt SOPS-encrypted manifests
# via KSOPS. ESO later keeps it in sync from AWS Secrets Manager (gitops/sys-dev/sops-age).
SOPS_AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
if kubectl --context "$HUB_CONTEXT" -n "$NAMESPACE" get secret argocd-sops-age >/dev/null 2>&1; then
  echo "==> SOPS age key secret argocd-sops-age already exists"
elif [[ -f "$SOPS_AGE_KEY_FILE" ]]; then
  echo "==> Creating SOPS age key secret from ${SOPS_AGE_KEY_FILE}"
  kubectl --context "$HUB_CONTEXT" -n "$NAMESPACE" create secret generic argocd-sops-age \
    --from-file=keys.txt="$SOPS_AGE_KEY_FILE" \
    --dry-run=client -o yaml \
    | kubectl --context "$HUB_CONTEXT" apply -f -
else
  echo "ERROR: SOPS age private key not found at ${SOPS_AGE_KEY_FILE}." >&2
  echo "Run ./scripts/sops-keygen.sh or set SOPS_AGE_KEY_FILE, then create the secret:" >&2
  echo "  kubectl --context ${HUB_CONTEXT} -n ${NAMESPACE} create secret generic argocd-sops-age --from-file=keys.txt=\$SOPS_AGE_KEY_FILE" >&2
  exit 1
fi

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
  2. Store the SOPS age private key in AWS Secrets Manager as gitops/sys-dev/sops-age
     (property keys.txt) and follow docs/sops-encryption.md.
     Other secrets are SOPS-encrypted in Git; edit them with:
       ./scripts/sops-edit.sh <file.enc.yaml>
  3. Forward the UI locally until an internal ALB/Ingress is configured:
       kubectl --context ${HUB_CONTEXT} -n ${NAMESPACE} port-forward svc/argocd-server 8080:80
     Then open http://localhost:8080 and log in through AWS IAM Identity Center.
EOF
