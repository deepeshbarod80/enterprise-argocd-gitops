# Architecture

## Goals

- One Argo CD control plane (hub) on **sys-dev** managing five EKS clusters.
- Repeatable GitOps for platform add-ons and business applications.
- No credentials or secrets in Git: AWS Secrets Manager via ESO + IRSA.
- Environment promotion through three branches (`develop`, `preview`, `master`).
- SSO-only human access through Dex + AWS IAM Identity Center.

## Hub-and-spoke design

The hub cluster `sys-dev` (ap-southeast-2) runs:

- Argo CD (chart `argo/argo-cd` 10.20.12, Argo CD 3.6.6) with Dex.
- Argo CD ApplicationSet controller and repo server.
- External Secrets Operator (installed on every cluster; hub one also syncs the Dex SAML cert).
- kube-prometheus-stack, ECK logging stack, and the business applications on the hub itself.

Spoke clusters (`pdx-preview`, `sys-prod`, `fra-prod`, `pdx-prod`) run the same per-cluster
platform and application stack, but **not** Argo CD. The hub reaches them through Argo CD
cluster Secrets (`argocd.argoproj.io/secret-type: cluster`) created by
`bootstrap/register-clusters.sh` using a dedicated `argocd-manager` ServiceAccount token.

### ApplicationSet and App-of-Apps

`bootstrap/root-appset.yaml` is applied once to the hub. Its list generator encodes the
cluster/branch matrix and creates one root Application per cluster:

| Root Application | Branch | Root source path | Target cluster |
|---|---|---|---|
| `root-sys-dev` | develop | `clusters/sys-dev/apps` | in-cluster |
| `root-pdx-preview` | preview | `clusters/pdx-preview/apps` | `pdx-preview` |
| `root-sys-prod` | master | `clusters/sys-prod/apps` | `sys-prod` |
| `root-fra-prod` | master | `clusters/fra-prod/apps` | `fra-prod` |
| `root-pdx-prod` | master | `clusters/pdx-prod/apps` | `pdx-prod` |

Every root Application is stored on the hub (`destination: in-cluster`, namespace `argocd`)
and syncs a directory of child Application manifests. Child Applications carry
`spec.destination.name` of the target cluster (the hub uses the built-in `in-cluster`
name) and `syncPolicy.automated` with `prune: true` and `selfHeal: true`.

Sync waves per cluster:

| Wave | Applications |
|---|---|
| 0 | `external-secrets`, `eck-operator` (CRDs/operators) |
| 1 | `external-secrets-config`, `monitoring`, `monitoring-config` |
| 2 | `logging`, `app-geocentric`, `app-heliocentric`, `app-heliocentric-no-pluto` (and `argocd-dex-secret` on sys-dev) |
| 3 | `fluent-bit` (depends on Logstash service) |

## Repository layout rationale

- `clusters/<cluster>/apps/` holds Argo CD `Application` objects, one directory per cluster.
  This makes an app-of-apps root a plain directory source; adding a cluster means adding
  one generator element and one directory.
- `apps/<app>/base` + `overlays/<cluster>` gives identical application code across all five
  environments with per-environment replicas, resources, image tags and AWS secret paths.
- `platform/` holds values/manifests for third-party components. Helm charts are pulled
  directly by Argo CD with multi-source Applications (`$values` reference source in Git),
  avoiding a separate chart museum or vendored charts.
- `bootstrap/` contains one-time hub setup and cluster registration. Everything after
  bootstrap is managed by Argo CD.

## Branch model

The repository tree is identical on `develop`, `preview` and `master`. The branch selected
in each cluster's root Application determines which version of the tree that cluster
reconciles. Promotion is a merge from `develop` → `preview` → `master`.

## Security boundaries

- `AppProject platform` manages platform add-ons with the upstream chart repositories
  allow-listed and namespaces restricted to platform namespaces.
- `AppProject applications` can only use this GitOps repository as a source, can only
  deploy to the three application namespaces, and has **no** cluster-scoped resource
  permissions.
- Human auth: Dex SAML to IAM Identity Center; local `admin` disabled; RBAC maps IdP
  groups to `admin`, `developer` and default `readonly`.
- Machine auth for Jenkins: local Argo CD account `jenkins` with an API token, restricted
  to the `applications` project (`gitops.enterprise/component=application` apps).
- ESO uses IRSA; no static AWS keys in Kubernetes or Git.
- Secrets committed to Git are SOPS-encrypted (age) and decrypted only in the hub Argo CD
  repo-server by KSOPS; the age private key is stored in AWS Secrets Manager and mounted
  from Kubernetes Secret `argocd-sops-age`. See `docs/sops-encryption.md`.
- Apache exporter drops all capabilities and disallows privilege escalation. Business app
  containers are third-party demo images and should be reviewed before production.

## Assumptions and prerequisites

- Each EKS cluster has the AWS EBS CSI driver installed and a `gp3` StorageClass
  (`storageClassName: gp3` is used by Prometheus and Elasticsearch PVCs). Change the
  values if your StorageClass has a different name.
- The hub can reach the spoke EKS API endpoints (VPC peering/Transit Gateway/VPN, private
  endpoint access, or a public endpoint restricted to trusted CIDRs). The Terraform repo
  creates private EKS endpoints by default.
- Each cluster's EKS OIDC provider exists (`enable_irsa = true` in the Terraform EKS
  module) and IAM roles `eso-<cluster>` trust the ESO ServiceAccount.
- An internal ALB/Ingress controller and ACM certificate are available for exposing Argo CD,
  Grafana and Kibana (not provisioned by this repository).
- The hub is on a **dev** cluster per requirement. Treat its control plane as production:
  enable backups, restrict RBAC, and consider a warm-standby Argo CD configuration for DR.
