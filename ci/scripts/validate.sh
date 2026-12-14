#!/usr/bin/env bash
# Build every Kustomize overlay to catch malformed YAML, invalid patches and
# missing resources. Safe to run on a laptop or Jenkins agent.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

if command -v kustomize >/dev/null 2>&1; then
  KUSTOMIZE=(kustomize build)
elif command -v kubectl >/dev/null 2>&1; then
  KUSTOMIZE=(kubectl kustomize)
else
  echo "kustomize/kubectl not found - install one of them to validate overlays" >&2
  exit 1
fi

shopt -s nullglob
overlays=(
  apps/*/overlays/*
  platform/logging/overlays/*
  platform/monitoring/overlays/*
  platform/external-secrets/clusters/*
  platform/argocd/overlays/*
)

checked=0
for dir in "${overlays[@]}"; do
  [[ -f "$dir/kustomization.yaml" ]] || continue
  "${KUSTOMIZE[@]}" "$dir" >/dev/null
  echo "kustomize OK: $dir"
  checked=$((checked + 1))
done

echo "Validated ${checked} overlays successfully."
