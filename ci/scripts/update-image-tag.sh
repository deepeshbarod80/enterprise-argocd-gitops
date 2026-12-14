#!/usr/bin/env bash
# Update an application's image tag (and optionally image repository) in the
# Kustomize overlays belonging to a GitOps branch.
#
# Usage:
#   update-image-tag.sh <app> <branch> <newTag> [newImageRepository]
#
# Examples:
#   update-image-tag.sh geocentric develop 1.2.3
#   update-image-tag.sh geocentric master 1.2.3 \
#     123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/geocentric
#
# Branch -> clusters:
#   develop -> sys-dev
#   preview -> pdx-preview
#   master  -> sys-prod, fra-prod, pdx-prod
set -euo pipefail

if [[ $# -lt 3 ]]; then
  sed -n '2,17p' "$0" >&2
  exit 1
fi

APP="$1"
BRANCH="$2"
NEW_TAG="$3"
NEW_NAME="${4:-}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

case "$BRANCH" in
  develop) CLUSTERS=(sys-dev) ;;
  preview) CLUSTERS=(pdx-preview) ;;
  master)  CLUSTERS=(sys-prod fra-prod pdx-prod) ;;
  *)
    echo "ERROR: branch '$BRANCH' is not one of develop, preview, master" >&2
    exit 1
    ;;
esac

for cluster in "${CLUSTERS[@]}"; do
  file="${REPO_ROOT}/apps/${APP}/overlays/${cluster}/kustomization.yaml"
  if [[ ! -f "$file" ]]; then
    echo "ERROR: overlay not found: $file" >&2
    exit 1
  fi

  tmp="$(mktemp)"
  awk -v new_tag="$NEW_TAG" -v new_name="$NEW_NAME" '
    BEGIN { in_images = 0; wrote_name = 0; wrote_tag = 0 }
    /^images:/ { in_images = 1; print; next }
    in_images && /^[^ ]/ { in_images = 0 }
    in_images && /^    newName:/ {
      if (new_name != "") {
        print "    newName: " new_name
      } else {
        print
      }
      wrote_name = 1
      next
    }
    in_images && /^    newTag:/ {
      if (new_name != "" && !wrote_name) {
        print "    newName: " new_name
        wrote_name = 1
      }
      print "    newTag: " new_tag
      wrote_tag = 1
      next
    }
    { print }
    END {
      if (!wrote_tag) {
        print "ERROR: no newTag line found under images:" > "/dev/stderr"
        exit 2
      }
    }
  ' "$file" > "$tmp"

  mv "$tmp" "$file"
  echo "updated ${file#"${REPO_ROOT}/"} -> ${NEW_NAME:-(same repo)}:${NEW_TAG}"
done
