#!/usr/bin/env bash
# Sync and wait for every business-application Argo CD Application labelled with
# a cluster name.
#
# Environment:
#   ARGOCD_SERVER      e.g. argocd.example.com (or host:port)
#   ARGOCD_AUTH_TOKEN  Argo CD API token stored in Jenkins credentials
#   ARGOCD_INSECURE    set to true only for self-signed TLS endpoints
#
# Usage:
#   argocd-sync.sh <sync|diff> <cluster> [cluster...]
set -euo pipefail

ACTION="${1:-sync}"
shift || true
CLUSTERS=("$@")

if [[ ${#CLUSTERS[@]} -eq 0 ]]; then
  echo "usage: $0 <sync|diff> <cluster> [cluster...]" >&2
  exit 1
fi
: "${ARGOCD_SERVER:?ARGOCD_SERVER must be set}"
: "${ARGOCD_AUTH_TOKEN:?ARGOCD_AUTH_TOKEN must be set}"

GLOBAL_FLAGS=(--grpc-web)
if [[ "${ARGOCD_INSECURE:-false}" == "true" ]]; then
  GLOBAL_FLAGS+=(--insecure)
fi

argocd login "$ARGOCD_SERVER" \
  --auth-token "$ARGOCD_AUTH_TOKEN" \
  "${GLOBAL_FLAGS[@]}" >/dev/null

for cluster in "${CLUSTERS[@]}"; do
  selector="gitops.enterprise/cluster=${cluster},gitops.enterprise/component=application"
  echo "==> cluster ${cluster} (selector ${selector})"
  if [[ "$ACTION" == "diff" ]]; then
    argocd "${GLOBAL_FLAGS[@]}" app diff -l "$selector" || true
  elif [[ "$ACTION" == "sync" ]]; then
    argocd "${GLOBAL_FLAGS[@]}" app sync -l "$selector" --prune --timeout 600
    argocd "${GLOBAL_FLAGS[@]}" app wait -l "$selector" --sync --health --timeout 900
  else
    echo "ERROR: action must be sync or diff" >&2
    exit 1
  fi
done
