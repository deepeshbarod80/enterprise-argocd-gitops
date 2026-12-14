#!/usr/bin/env bash
# Generate an age keypair for SOPS encryption on this workstation.
# The private key stays outside Git. Add the printed public key to .sops.yaml,
# back up the private key, and store it in AWS Secrets Manager for Argo CD.
set -euo pipefail

KEY_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"

if [[ -f "$KEY_FILE" ]]; then
  echo "Age key already exists at $KEY_FILE (refusing to overwrite)."
  age-keygen -y "$KEY_FILE"
  exit 0
fi

mkdir -p "$(dirname "$KEY_FILE")"
chmod 700 "$(dirname "$KEY_FILE")"
age-keygen -o "$KEY_FILE"
chmod 600 "$KEY_FILE"

echo "Created age key: $KEY_FILE"
echo "Public key (safe to commit in .sops.yaml):"
age-keygen -y "$KEY_FILE"
echo
echo "Back up $KEY_FILE securely. To let Argo CD decrypt SOPS secrets:"
echo "  1. Store the file in AWS Secrets Manager as property 'keys.txt' of secret gitops/sys-dev/sops-age"
echo "  2. Bootstrap creates Kubernetes Secret argocd-sops-age in namespace argocd"
echo "  3. Never commit the private key to Git"
