# Bootstrap order

1. Edit placeholders: `deepeshbarod80`, `argocd.example.com`, `REPLACE_AWS_ACCOUNT_ID`,
   IAM Identity Center `ssoURL`, and EKS cluster names in `clusters.env`.
2. Ensure kubeconfig has a context for the hub (`sys-dev`; or set `HUB_CONTEXT`).
3. Run `./bootstrap/argocd/install.sh` — installs Argo CD (Helm chart 10.20.12), applies
   AppProjects and the root ApplicationSet.
4. Run `./bootstrap/register-clusters.sh` — applies RBAC to each spoke, creates
   `argocd-manager` tokens and hub cluster Secrets.
5. Create AWS Secrets Manager secrets in each cluster's region
   (`docs/secrets-aws-secrets-manager.md`) and the ESO IRSA roles.
6. Expose Argo CD over TLS and complete IAM Identity Center SAML setup
   (`docs/authentication-dex-aws-sso.md`).
7. Push `develop`, `preview`, `master` branches and watch the roots sync in Argo CD.
