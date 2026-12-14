#!/usr/bin/env bash
# Edit a SOPS-encrypted Secret in place using $EDITOR.
# Requires the age private key (SOPS_AGE_KEY_FILE or ~/.config/sops/age/keys.txt).
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <path/secret.enc.yaml>" >&2
  exit 1
fi

exec sops edit "$1"
