# syntax=docker/dockerfile:1
# Custom Argo CD repo-server image with KSOPS (Kustomize SOPS plugin).
# KSOPS embeds SOPS decryption (age + cloud KMS), so no separate sops binary is required.
ARG ARGOCD_VERSION=v3.6.6
ARG KSOPS_VERSION=v4.5.1

FROM viaductoss/ksops:${KSOPS_VERSION} AS ksops

FROM quay.io/argoproj/argocd:${ARGOCD_VERSION}

USER root

# Replace the bundled kustomize with the KSOPS-compatible build and add ksops.
COPY --from=ksops /usr/local/bin/kustomize /usr/local/bin/kustomize
COPY --from=ksops /usr/local/bin/ksops /usr/local/bin/ksops
RUN chmod 0755 /usr/local/bin/kustomize /usr/local/bin/ksops

# Match the non-root user used by the official Argo CD image.
USER 999
