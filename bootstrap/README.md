# Bootstrap order

1. Edit placeholders: `argocd.example.com`, `REPLACE_AWS_ACCOUNT_ID`,
   IAM Identity Center `ssoURL`, and EKS cluster names in `clusters.env`.
   Replace SOPS secret placeholders (`REPLACE_WITH_*`) with `./scripts/sops-edit.sh`.
2. Build and push the custom Argo CD repo-server image with KSOPS
   (`scripts/build-argocd-ksops-image.sh <ecr-image> --push`) and set
   `repoServer.image.repository`/`tag` in `bootstrap/argocd/values.yaml`.
3. Ensure the SOPS age private key exists at `~/.config/sops/age/keys.txt`
   (or set `SOPS_AGE_KEY_FILE`). `.sops.yaml` contains the matching public key.
4. Ensure kubeconfig has a context for the hub (`sys-dev`; or set `HUB_CONTEXT`).
5. Run `./bootstrap/argocd/install.sh` — creates the `argocd-sops-age` Secret from the
   age key file, installs Argo CD (Helm chart 10.20.12 with KSOPS), applies AppProjects
   and the root ApplicationSet.
6. Run `./bootstrap/register-clusters.sh` — applies RBAC to each spoke, creates
   `argocd-manager` tokens and hub cluster Secrets.
7. Store the SOPS age private key in AWS Secrets Manager as `gitops/sys-dev/sops-age`
   (property `keys.txt`, region ap-southeast-2) and create the ESO IRSA roles
   (`docs/sops-encryption.md`, `docs/secrets-aws-secrets-manager.md`).
8. Expose Argo CD over TLS and complete IAM Identity Center SAML setup
   (`docs/authentication-dex-aws-sso.md`).
9. Push `develop`, `preview`, `master` branches and watch the roots sync in Argo CD.
