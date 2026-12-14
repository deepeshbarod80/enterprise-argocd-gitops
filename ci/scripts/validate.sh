#!/usr/bin/env bash
# Build every Kustomize overlay (including KSOPS decryption of SOPS-encrypted
# secrets) and enforce basic SOPS hygiene. Safe to run on a laptop or Jenkins.
#
# Requirements:
#   - kustomize v5 with exec plugin support in PATH
#   - ksops in PATH
#   - SOPS age private key at SOPS_AGE_KEY_FILE or ~/.config/sops/age/keys.txt
#   - sops CLI (only needed for editing/encrypting secrets)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

if ! command -v kustomize >/dev/null 2>&1; then
  echo "ERROR: kustomize not found. KSOPS requires kustomize v5 (not kubectl kustomize)." >&2
  exit 1
fi
if ! command -v ksops >/dev/null 2>&1; then
  echo "ERROR: ksops not found in PATH. Install viaduct-ai/kustomize-sops v4.5.1." >&2
  exit 1
fi

SOPS_KEY="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
if [[ ! -f "$SOPS_KEY" ]]; then
  echo "ERROR: SOPS age private key not found at ${SOPS_KEY}. Set SOPS_AGE_KEY_FILE." >&2
  exit 1
fi

echo "==> Checking SOPS hygiene"
plaintext_bad=0
while IFS= read -r -d '' f; do
  case "$f" in
    *.example.yaml|*.example.yml) continue ;;
  esac
  if grep -q '^kind: Secret$' "$f" \
    && grep -qE '^(data|stringData):' "$f" \
    && ! grep -q '^sops:' "$f"; then
    echo "ERROR: plaintext Secret manifest found (not SOPS-encrypted): $f" >&2
    plaintext_bad=1
  fi
done < <(find apps platform clusters bootstrap -type f \( -name '*.yaml' -o -name '*.yml' \) -print0)

if [[ "$plaintext_bad" -ne 0 ]]; then
  echo "Encrypt secrets with ./scripts/sops-encrypt.sh and remove the plaintext file." >&2
  exit 1
fi

encrypted_bad=0
while IFS= read -r -d '' f; do
  if ! grep -q '^sops:' "$f" || ! grep -q 'ENC\[AES256_GCM' "$f"; then
    echo "ERROR: file is not SOPS-encrypted or is corrupted: $f" >&2
    encrypted_bad=1
  fi
done < <(find apps platform clusters bootstrap -type f -name 'secret.enc.yaml' -print0)

if [[ "$encrypted_bad" -ne 0 ]]; then
  exit 1
fi

echo "==> Building Kustomize overlays with KSOPS"
KUSTOMIZE=(kustomize build --enable-alpha-plugins --enable-exec)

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
