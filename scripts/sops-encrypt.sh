#!/usr/bin/env bash
# Encrypt a plaintext YAML file into a SOPS-encrypted Secret manifest.
#
# Usage: scripts/sops-encrypt.sh <plaintext.yaml> <path/secret.enc.yaml>
#
# The destination name must end in secret.enc.yaml so it matches .sops.yaml.
# The plaintext input file is NOT deleted automatically.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <plaintext.yaml> <path/secret.enc.yaml>" >&2
  exit 1
fi

SRC="$1"
DEST="$2"

if [[ "$DEST" != *.enc.yaml ]]; then
  echo "ERROR: destination must end with .enc.yaml (got $DEST)" >&2
  exit 1
fi
if [[ ! -f "$SRC" ]]; then
  echo "ERROR: source file not found: $SRC" >&2
  exit 1
fi
if [[ -e "$DEST" ]]; then
  echo "ERROR: destination already exists: $DEST (use 'sops edit $DEST' to update)" >&2
  exit 1
fi

mkdir -p "$(dirname "$DEST")"
sops --encrypt --filename-override "$DEST" "$SRC" > "$DEST"
chmod 644 "$DEST"
echo "Encrypted $DEST"
echo "REMINDER: delete the plaintext file $SRC and do not commit it."
