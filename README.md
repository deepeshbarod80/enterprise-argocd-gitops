# Enterprise Argo CD GitOps

GitOps control plane for **five Amazon EKS clusters** with a single Argo CD hub on
**`sys-dev`** (Sydney, `ap-southeast-2`) and a hub-and-spoke App-of-Apps model.

All cluster configuration, platform add-ons and business application manifests live
in this repository. Secrets never live in Git; they are read from **AWS Secrets Manager**
through External Secrets Operator (ESO) using IRSA. Jenkins builds application images,
pushes them to ECR, and promotes tags into the branch mapped to the target environment.

## Cluster and branch matrix

| Cluster | Role | Git branch | AWS region | Argo CD destination |
|---|---|---|---|---|
| `sys-dev` | hub | `develop` | ap-southeast-2 | `in-cluster` |
| `pdx-preview` | spoke | `preview` | us-west-2 | `pdx-preview` |
| `sys-prod` | spoke | `master` | ap-southeast-2 | `sys-prod` |
| `fra-prod` | spoke | `master` | eu-central-1 | `fra-prod` |
| `pdx-prod` | spoke | `master` | us-west-2 | `pdx-prod` |

- `develop` → `sys-dev`
- `preview` → `pdx-preview`
- `master` → `sys-prod`, `fra-prod`, `pdx-prod`

The same application manifests are deployed to all five clusters. Branches promote the
same tree: merge `develop` → `preview` → `master`. See `docs/branch-and-promotion.md`.

## Architecture

```mermaid
flowchart LR
    Dev["develop branch"] --> Hub
    Prev["preview branch"] --> Hub
    Master["master branch"] --> Hub
    subgraph HubCluster["EKS sys-dev (ap-southeast-2) — HUB"]
      Hub["Argo CD (HA) + Dex + ApplicationSet"]
      Hub --> ESO["External Secrets Operator (IRSA)"]
      Hub --> Mon["kube-prometheus-stack"]
      Hub --> Log["ECK: Elasticsearch / Kibana + Logstash + Fluent Bit"]
      Hub --> Apps["geocentric / heliocentric / heliocentric-no-pluto"]
      Hub --> Dex["Dex (SAML) <-> AWS IAM Identity Center"]
    end
    Hub -->|in-cluster| sysdev["sys-dev"]
    Hub -->|cluster secret| pdxprev["pdx-preview (us-west-2)"]
    Hub -->|cluster secret| sysprod["sys-prod (ap-southeast-2)"]
    Hub -->|cluster secret| fraprod["fra-prod (eu-central-1)"]
    Hub -->|cluster secret| pdxprod["pdx-prod (us-west-2)"]
    SM["AWS Secrets Manager<br/>per cluster/region"] --> ESO
    Jenkins["Jenkins app pipeline"] -->|build, push ECR, bump tag| Dev
    Jenkins --> Prev
    Jenkins --> Master
```

### App-of-Apps hierarchy

```text
Argo CD hub (sys-dev)
└── ApplicationSet cluster-roots                 (bootstrap/root-appset.yaml)
    ├── root-sys-dev      @ develop -> clusters/sys-dev/apps
    ├── root-pdx-preview  @ preview -> clusters/pdx-preview/apps
    ├── root-sys-prod     @ master  -> clusters/sys-prod/apps
    ├── root-fra-prod     @ master  -> clusters/fra-prod/apps
    └── root-pdx-prod     @ master  -> clusters/pdx-prod/apps
        └── <cluster>-* Applications             (clusters/<cluster>/apps/*.yaml)
            ├── platform: ESO, ESO config, kube-prometheus-stack, monitoring config,
            │             ECK operator, logging (ES/Kibana/Logstash), Fluent Bit
            └── applications: geocentric, heliocentric, heliocentric-no-pluto
```

Every Application uses automated `prune: true` and `selfHeal: true`.

## Repository layout

```text
enterprise-argocd-gitops/
├── bootstrap/
│   ├── clusters.env                    # cluster/region/branch/EKS-name matrix for scripts
│   ├── root-appset.yaml                # ApplicationSet: one root app-of-apps per cluster
│   ├── register-clusters.sh            # creates Argo CD cluster secrets for spokes
│   ├── remote-cluster-rbac.yaml        # argocd-manager SA/ClusterRoleBinding on spokes
│   └── argocd/                         # hub Helm values (Dex+SSO, RBAC), AppProjects, install.sh
├── clusters/<cluster>/
│   ├── cluster.yaml                    # non-applied metadata
│   └── apps/                           # child Application manifests (app-of-apps payload)
├── apps/<app>/
│   ├── base/                           # Deployment, Services, ServiceMonitor, ExternalSecret
│   └── overlays/<cluster>/             # Kustomize: replicas, resources, image, secret path
├── platform/
│   ├── external-secrets/               # Helm values per cluster + ClusterSecretStore
│   ├── monitoring/                     # kube-prometheus-stack values + Grafana ExternalSecret
│   ├── logging/                        # ECK operator, ES/Kibana/Logstash, Fluent Bit
│   └── argocd/overlays/sys-dev/        # ESO-synced Dex SAML certificate secret
├── ci/
│   ├── scripts/                        # validate.sh, update-image-tag.sh, argocd-sync.sh
│   └── jenkins/Jenkinsfile.app         # template pipeline for application repos
├── Jenkinsfile                         # GitOps repo validation + Argo CD sync pipeline
└── docs/                               # design, runbooks, authentication and onboarding guides
```

## Requirement mapping

| # | Requirement | Implementation | Guide |
|---|---|---|---|
| 1 | Secrets via AWS Secrets Manager | ESO + `ClusterSecretStore` per cluster (IRSA), `ExternalSecret` per app and Grafana; no secrets in Git | `docs/secrets-aws-secrets-manager.md` |
| 2 | Jenkins CI/CD integration | Root `Jenkinsfile` (validate + Argo CD sync) and `ci/jenkins/Jenkinsfile.app` (build → ECR → git tag bump) | `docs/jenkins-cicd.md` |
| 3 | Prometheus, Grafana, Elasticsearch, Logstash, Kibana | kube-prometheus-stack per cluster; ECK + ES/Kibana CRs + Logstash + Fluent Bit DaemonSet | `docs/observability.md` |
| 4 | Auto-prune and auto-sync | `syncPolicy.automated` with `prune: true`, `selfHeal: true` on all Applications | `clusters/*/apps/*.yaml` |
| 5 | App-of-Apps with geocentric/heliocentric/heliocentric-no-pluto | ApplicationSet → per-cluster root → child Applications; app manifests adapted from old repo with Kustomize overlays | `apps/`, `clusters/` |
| 6 | Same app code across 5 envs via 3 branches | Branch→cluster ApplicationSet mapping; identical tree on `develop`, `preview`, `master`; promotion by merge | `docs/branch-and-promotion.md` |
| 7 | Dex + AWS SSO via IAM Identity Center | Argo CD bundled Dex SAML connector to IAM Identity Center; group-based RBAC; local admin disabled | `docs/authentication-dex-aws-sso.md` |
| 8 | Convert vs new repo | New clean repository (`enterprise-argocd-gitops`); original `gitops-argocd` left untouched as source for app manifests | this file |

## Quick start

1. **Create the GitHub repository** and replace placeholders:
   - `deepeshbarod80` everywhere (`grep -R deepeshbarod80 .`)
   - `argocd.example.com` in `bootstrap/argocd/values.yaml`
   - `REPLACE_AWS_ACCOUNT_ID` in `platform/**/values-*.yaml`
   - EKS cluster names in `bootstrap/clusters.env`
   - `REPLACE_WITH_IAM_IDENTITY_CENTER_SAML_SSO_URL` in `bootstrap/argocd/values.yaml`
2. **Prerequisites per EKS cluster**: AWS EBS CSI driver add-on and a `gp3` StorageClass
   (used by Prometheus and Elasticsearch PVCs), node-instance IAM permissions for ECR pull,
   and network reachability from the hub to each spoke's EKS API endpoint.
3. **Bootstrap the hub** on `sys-dev`:
   ```bash
   HUB_CONTEXT=sys-dev ./bootstrap/argocd/install.sh
   HUB_CONTEXT=sys-dev ./bootstrap/register-clusters.sh
   ```
4. **Create AWS Secrets Manager secrets** (`docs/secrets-aws-secrets-manager.md`) and the
   IAM roles for ESO IRSA (`eso-<cluster>`).
5. **Expose Argo CD** via an internal ALB/Ingress (enable `server.ingress` in
   `bootstrap/argocd/values.yaml`) and register the callback/entity values in
   IAM Identity Center (`docs/authentication-dex-aws-sso.md`).
6. **Configure Jenkins** credentials and jobs (`docs/jenkins-cicd.md`).
7. **Push branches**:
   ```bash
   git remote add origin git@github.com:deepeshbarod80/enterprise-argocd-gitops.git
   git push -u origin develop preview master
   ```

## Applications included

| App | Namespace | Source manifests |
|---|---|---|
| geocentric | `geocentric` | adapted from existing `gitops-argocd/declarative/manifests/geocentric-model` |
| heliocentric | `heliocentric` | adapted from `heliocentric-model` |
| heliocentric-no-pluto | `heliocentric-no-pluto` | adapted from `heliocentric-model-no-pluto` |

Each app keeps its Apache exporter sidecar and ServiceMonitor. Services are `ClusterIP`
(change to Ingress/ALB per your exposure requirements). Secrets are injected from
`<app>-secret` via `envFrom`.

## Important notes

- The existing `gitops-argocd` repository was **not modified**. This is a clean
  enterprise layout; you can archive or delete the old demo repository after migration.
- All `REPLACE_*` values are placeholders and must be reviewed before applying to AWS.
- Application source images are still the original public demo images
  (`siddharth67/...`) until Jenkins pushes to ECR and `update-image-tag.sh` sets `newName`.
- This repo has been generated and Kustomize-validated locally, but has not been
  applied to real EKS clusters in this session. Validate with `./ci/scripts/validate.sh`
  and review `helm template` output before production rollout.
