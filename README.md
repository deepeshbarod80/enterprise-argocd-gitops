# Enterprise Argo CD GitOps

GitOps control plane for **five Amazon EKS clusters** with a single Argo CD hub on
**`sys-dev`** (Sydney, `ap-southeast-2`) and a hub-and-spoke App-of-Apps model.

All cluster configuration, platform add-ons and business application manifests live
in this repository. Kubernetes Secrets are **SOPS-encrypted in Git** (age recipient in
`.sops.yaml`) and decrypted at render time by **KSOPS** in the Argo CD repo-server; the
SOPS age private key is stored in **AWS Secrets Manager** and synced by External Secrets
Operator (ESO) via IRSA. Jenkins builds application images, pushes them to ECR, and
promotes tags into the branch mapped to the target environment.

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
      Hub --> SOPS["KSOPS in repo-server<br/>decrypts SOPS secrets"]
      Hub --> ESO["External Secrets Operator (IRSA)<br/>syncs SOPS age key"]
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
    SM["AWS Secrets Manager<br/>gitops/sys-dev/sops-age"] --> ESO
    SOPS -->|encrypted secret.enc.yaml| GitSecrets["GitHub: SOPS-encrypted Secrets"]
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
├── .sops.yaml                          # SOPS creation rules (age public key, encrypted_regex)
├── bootstrap/
│   ├── clusters.env                    # cluster/region/branch/EKS-name matrix for scripts
│   ├── root-appset.yaml                # ApplicationSet: one root app-of-apps per cluster
│   ├── register-clusters.sh            # creates Argo CD cluster secrets for spokes
│   ├── remote-cluster-rbac.yaml        # argocd-manager SA/ClusterRoleBinding on spokes
│   └── argocd/                         # hub Helm values (Dex+SSO, RBAC, KSOPS image), install.sh
├── clusters/<cluster>/
│   ├── cluster.yaml                    # non-applied metadata
│   └── apps/                           # child Application manifests (app-of-apps payload)
├── apps/<app>/
│   ├── base/                           # Deployment, Services, ServiceMonitor
│   └── overlays/<cluster>/             # Kustomize: replicas, resources, image, SOPS secret
├── platform/
│   ├── external-secrets/               # ESO Helm values per cluster + ClusterSecretStore
│   ├── monitoring/                     # kube-prometheus-stack values + SOPS Grafana secret
│   ├── logging/                        # ECK operator, ES/Kibana/Logstash, Fluent Bit
│   └── argocd/overlays/sys-dev/        # SOPS Dex cert + ESO sync of SOPS age key
├── docker/argocd-ksops/Dockerfile      # custom Argo CD repo-server image with KSOPS
├── scripts/                            # sops-keygen/encrypt/edit/decrypt + image build scripts
├── ci/
│   ├── scripts/                        # validate.sh, update-image-tag.sh, argocd-sync.sh
│   └── jenkins/Jenkinsfile.app         # template pipeline for application repos
├── Jenkinsfile                         # GitOps repo validation + Argo CD sync pipeline
└── docs/                               # design, runbooks, authentication, onboarding and Argo CD CLI guides
    └── argocd-cli/                     # complete argocd command reference by category
```

## Requirement mapping

| # | Requirement | Implementation | Guide |
|---|---|---|---|
| 1 | Secrets via AWS Secrets Manager + SOPS in GitHub | SOPS-encrypted `secret.enc.yaml` manifests in Git decrypted by KSOPS (custom Argo CD repo-server image); SOPS age private key stored in AWS Secrets Manager via ESO/IRSA | `docs/sops-encryption.md`, `docs/secrets-aws-secrets-manager.md` |
| 2 | Jenkins CI/CD integration | Root `Jenkinsfile` (validate + Argo CD sync) and `ci/jenkins/Jenkinsfile.app` (build → ECR → git tag bump) | `docs/jenkins-cicd.md` |
| 3 | Prometheus, Grafana, Elasticsearch, Logstash, Kibana | kube-prometheus-stack per cluster; ECK + ES/Kibana CRs + Logstash + Fluent Bit DaemonSet | `docs/observability.md` |
| 4 | Auto-prune and auto-sync | `syncPolicy.automated` with `prune: true`, `selfHeal: true` on all Applications | `clusters/*/apps/*.yaml` |
| 5 | App-of-Apps with geocentric/heliocentric/heliocentric-no-pluto | ApplicationSet → per-cluster root → child Applications; app manifests adapted from old repo with Kustomize overlays | `apps/`, `clusters/` |
| 6 | Same app code across 5 envs via 3 branches | Branch→cluster ApplicationSet mapping; identical tree on `develop`, `preview`, `master`; promotion by merge | `docs/branch-and-promotion.md` |
| 7 | Dex + AWS SSO via IAM Identity Center | Argo CD bundled Dex SAML connector to IAM Identity Center; group-based RBAC; local admin disabled | `docs/authentication-dex-aws-sso.md` |
| 8 | Convert vs new repo | New clean repository (`enterprise-argocd-gitops`); original `gitops-argocd` left untouched as source for app manifests | this file |
| 9 | SOPS encryption in GitHub | `.sops.yaml` (age), encrypted `secret.enc.yaml` per app/cluster/Grafana/Dex, KSOPS plugin in custom repo-server image, plaintext-secret validation, sops helper scripts | `docs/sops-encryption.md` |

## Quick start

1. **Create the GitHub repository** and replace placeholders:
   - `REPLACE_AWS_ACCOUNT_ID` in `bootstrap/argocd/values.yaml`, `platform/**/values-*.yaml`
   - `argocd.example.com` in `bootstrap/argocd/values.yaml`
   - EKS cluster names in `bootstrap/clusters.env`
   - `REPLACE_WITH_IAM_IDENTITY_CENTER_SAML_SSO_URL` in `bootstrap/argocd/values.yaml`
   - decrypted secret placeholder values (`REPLACE_WITH_*`) using
     `./scripts/sops-edit.sh <file.enc.yaml>` (see `docs/sops-encryption.md`)
2. **Build and push the custom Argo CD repo-server image** with KSOPS:
   ```bash
   ./scripts/build-argocd-ksops-image.sh \
     123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/argocd-ksops:v3.6.6-ksops-v4.5.1 \
     --push
   ```
   Set `repoServer.image.repository`/`tag` in `bootstrap/argocd/values.yaml`.
3. **SOPS age key**: `.sops.yaml` contains the age public key. The matching private key
   is at `~/.config/sops/age/keys.txt` locally (never commit it). Back it up to AWS Secrets
   Manager as `gitops/sys-dev/sops-age` (property `keys.txt`); bootstrap creates the
   Kubernetes Secret `argocd/argocd-sops-age` from the local key file.
4. **Prerequisites per EKS cluster**: AWS EBS CSI driver add-on and a `gp3` StorageClass
   (used by Prometheus and Elasticsearch PVCs), node-instance IAM permissions for ECR pull,
   and network reachability from the hub to each spoke's EKS API endpoint.
5. **Bootstrap the hub** on `sys-dev` (requires the age key file and the custom image):
   ```bash
   HUB_CONTEXT=sys-dev ./bootstrap/argocd/install.sh
   HUB_CONTEXT=sys-dev ./bootstrap/register-clusters.sh
   ```
6. **Create the ESO IRSA roles** (`eso-<cluster>`) and the AWS Secrets Manager secret
   `gitops/sys-dev/sops-age` (`docs/sops-encryption.md`,
   `docs/secrets-aws-secrets-manager.md`).
7. **Expose Argo CD** via an internal ALB/Ingress (enable `server.ingress` in
   `bootstrap/argocd/values.yaml`) and register the callback/entity values in
   IAM Identity Center (`docs/authentication-dex-aws-sso.md`).
8. **Configure Jenkins** credentials (`sops-age-key` file credential + `argocd-sync-token`)
   and jobs (`docs/jenkins-cicd.md`).
9. **Push branches**:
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
(change to Ingress/ALB per your exposure requirements). Secrets are SOPS-encrypted
`secret.enc.yaml` manifests generated into `<app>-secret` and injected via `envFrom`.

## Documentation

| Guide | Contents |
|---|---|
| [`docs/argocd-cli/README.md`](docs/argocd-cli/README.md) | Argo CD CLI command reference index, global flags, version notes |
| [`docs/argocd-cli/01-auth-context-accounts.md`](docs/argocd-cli/01-auth-context-accounts.md) | `login`, `logout`, `relogin`, `context`, `account`, `version`, `completion` |
| [`docs/argocd-cli/02-applications.md`](docs/argocd-cli/02-applications.md) | All `argocd app` commands and repo-specific examples |
| [`docs/argocd-cli/03-applicationsets.md`](docs/argocd-cli/03-applicationsets.md) | `argocd appset` and `cluster-roots` ApplicationSet |
| [`docs/argocd-cli/04-clusters.md`](docs/argocd-cli/04-clusters.md) | `argocd cluster` / `admin cluster` commands and spoke registration |
| [`docs/argocd-cli/05-repositories-certs-gpg.md`](docs/argocd-cli/05-repositories-certs-gpg.md) | `repo`, `repocreds`, `cert`, `gpg` |
| [`docs/argocd-cli/06-projects.md`](docs/argocd-cli/06-projects.md) | `argocd proj` — sources, destinations, roles, tokens, sync windows, resource lists |
| [`docs/argocd-cli/07-admin.md`](docs/argocd-cli/07-admin.md) | `argocd admin` — export/import, dashboard, settings validation, notifications |
| [`docs/argocd-cli/08-enterprise-workflows.md`](docs/argocd-cli/08-enterprise-workflows.md) | Day-2 sync, promotion, rollback, freezes, Jenkins tokens, disaster recovery |
| [`docs/argocd-cli/09-cheatsheet.md`](docs/argocd-cli/09-cheatsheet.md) | One-page CLI cheat sheet |
| [`docs/architecture.md`](docs/architecture.md) | Hub/spoke and app-of-apps architecture |
| [`docs/runbook.md`](docs/runbook.md) | Operations runbook and troubleshooting |
| [`docs/branch-and-promotion.md`](docs/branch-and-promotion.md) | Branch-to-cluster promotion model |
| [`docs/sops-encryption.md`](docs/sops-encryption.md) | SOPS/KSOPS secret workflow |
| [`docs/authentication-dex-aws-sso.md`](docs/authentication-dex-aws-sso.md) | Dex + AWS IAM Identity Center SSO |

## Important notes

- The existing `gitops-argocd` repository was **not modified**. This is a clean
  enterprise layout; you can archive or delete the old demo repository after migration.
- All `REPLACE_*` values are placeholders and must be reviewed before applying to AWS.
- Application source images are still the original public demo images
  (`siddharth67/...`) until Jenkins pushes to ECR and `update-image-tag.sh` sets `newName`.
- This repo has been generated and validated locally (Kustomize + KSOPS decrypted the
  21 SOPS secrets), but has not been applied to real EKS clusters in this session.
  Validate with `./ci/scripts/validate.sh` (needs `kustomize` v5, `ksops` and the age
  private key) and review `helm template` output before production rollout.
- Encrypted `secret.enc.yaml` files currently contain placeholder values
  (`REPLACE_WITH_*`); replace them with `./scripts/sops-edit.sh` before deployment.
