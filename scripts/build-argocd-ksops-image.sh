#!/usr/bin/env bash
# Build the custom Argo CD repo-server image that includes KSOPS + kustomize.
#
# Usage:
#   scripts/build-argocd-ksops-image.sh <image-uri> [--push]
#
# Example:
#   scripts/build-argocd-ksops-image.sh \
#     123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/argocd-ksops:v3.6.6-ksops-v4.5.1 --push
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <image-uri> [--push]" >&2
  exit 1
fi

IMAGE="$1"
PUSH="${2:-}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.6}"
KSOPS_VERSION="${KSOPS_VERSION:-v4.5.1}"

docker build \
  --build-arg "ARGOCD_VERSION=${ARGOCD_VERSION}" \
  --build-arg "KSOPS_VERSION=${KSOPS_VERSION}" \
  -t "$IMAGE" \
  -f "$REPO_ROOT/docker/argocd-ksops/Dockerfile" \
  "$REPO_ROOT/docker/argocd-ksops"

if [[ "$PUSH" == "--push" ]]; then
  REGISTRY="${IMAGE%%/*}"
  REGION="${REGISTRY#*.dkr.ecr.}"
  REGION="${REGION%%.*}"
  aws ecr get-login-password --region "$REGION" \
    | docker login --username AWS --password-stdin "$REGISTRY"
  docker push "$IMAGE"
fi
