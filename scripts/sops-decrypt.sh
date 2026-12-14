#!/usr/bin/env bash
# Print the decrypted contents of a SOPS-encrypted manifest to stdout.
# Be careful not to paste the output into Git or chat logs.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <path/secret.enc.yaml>" >&2
  exit 1
fi

exec sops --decrypt "$1"
