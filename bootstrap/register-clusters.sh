#!/usr/bin/env bash
# Register the four spoke clusters with the Argo CD hub (sys-dev).
# Reads cluster metadata from bootstrap/clusters.env.
#
# Requirements: aws CLI v2, kubectl, base64, a hub kubeconfig context named
# "$HUB_CONTEXT" (default: sys-dev), and AWS credentials that can run
# `aws eks update-kubeconfig` + create the manager RBAC in each spoke cluster.
#
# Tokens are generated in the spoke clusters and written straight into the hub's
# argocd namespace as Argo CD cluster Secrets. They are never committed to Git.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HUB_CONTEXT="${HUB_CONTEXT:-sys-dev}"
MATRIX="$REPO_ROOT/bootstrap/clusters.env"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

if ! kubectl config get-contexts "$HUB_CONTEXT" >/dev/null 2>&1; then
  echo "ERROR: hub context '$HUB_CONTEXT' not found in kubeconfig." >&2
  exit 1
fi

while IFS='|' read -r cluster region eks_name branch dest; do
  case "$cluster" in ''|'#'*) continue ;; esac
  if [[ "$dest" == "in-cluster" ]]; then
    echo "==> Skipping hub cluster $cluster (in-cluster destination)"
    continue
  fi
  if [[ "$eks_name" == REPLACE_* ]]; then
    echo "ERROR: replace eks cluster name placeholder for $cluster in $MATRIX" >&2
    exit 1
  fi

  echo "==> Registering spoke cluster $cluster ($eks_name, $region)"
  KUBECONFIG_FILE="$TMPDIR/$cluster.kubeconfig"
  aws eks update-kubeconfig \
    --kubeconfig "$KUBECONFIG_FILE" \
    --name "$eks_name" \
    --region "$region" \
    --alias "$cluster"

  kubectl --kubeconfig "$KUBECONFIG_FILE" apply -f "$REPO_ROOT/bootstrap/remote-cluster-rbac.yaml"

  echo "    waiting for ServiceAccount token to be populated..."
  token_b64=""
  for _ in $(seq 1 30); do
    token_b64="$(kubectl --kubeconfig "$KUBECONFIG_FILE" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.token}' 2>/dev/null || true)"
    [[ -n "$token_b64" ]] && break
    sleep 2
  done
  if [[ -z "$token_b64" ]]; then
    echo "ERROR: token for argocd-manager-token was not populated in $cluster" >&2
    exit 1
  fi

  token="$(printf '%s' "$token_b64" | base64 -d)"
  ca_data="$(kubectl --kubeconfig "$KUBECONFIG_FILE" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.ca\.crt}')"
  server="$(kubectl --kubeconfig "$KUBECONFIG_FILE" config view --minify -o jsonpath='{.clusters[0].cluster.server}')"

  # Base64url tokens and base64 CA data contain no characters requiring JSON escaping.
  config_json="$(printf '{"bearerToken":"%s","tlsClientConfig":{"insecure":false,"caData":"%s"}}' "$token" "$ca_data")"

  kubectl --context "$HUB_CONTEXT" -n argocd create secret generic "cluster-${cluster}" \
    --from-literal=name="$cluster" \
    --from-literal=server="$server" \
    --from-literal=config="$config_json" \
    --dry-run=client -o yaml \
    | kubectl --context "$HUB_CONTEXT" apply -f -
  kubectl --context "$HUB_CONTEXT" -n argocd label secret "cluster-${cluster}" \
    argocd.argoproj.io/secret-type=cluster \
    "gitops.enterprise/cluster=${cluster}" \
    --overwrite
  echo "    registered $cluster -> $server"
done < "$MATRIX"

echo "Cluster registration complete. Verify with: kubectl --context $HUB_CONTEXT -n argocd get secrets -l argocd.argoproj.io/secret-type=cluster"
