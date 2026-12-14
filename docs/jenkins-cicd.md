# Jenkins CI/CD integration

Two pipelines are provided:

1. **GitOps repository pipeline** (`Jenkinsfile` at repo root) — validates Kustomize
   overlays on every push and asks Argo CD to sync the cluster(s) mapped to the branch.
2. **Application repository pipeline template** (`ci/jenkins/Jenkinsfile.app`) — builds
   the app, pushes an image to ECR, and bumps the image tag in this GitOps repository.

## GitOps repository pipeline

Jenkins multibranch job pointing at this repository:

- `develop` → `./ci/scripts/argocd-sync.sh <mode> sys-dev`
- `preview` → `./ci/scripts/argocd-sync.sh <mode> pdx-preview`
- `master` → `./ci/scripts/argocd-sync.sh <mode> sys-prod fra-prod pdx-prod`

Stages:

1. `Checkout`
2. `Validate manifests` — `ci/scripts/validate.sh` (SOPS hygiene checks + Kustomize build
   with `--enable-alpha-plugins --enable-exec` via KSOPS for every overlay)
3. `Determine target clusters` — branch mapping
4. `Argo CD sync` — logs in with an API token and runs `argocd app sync`/`wait` with label
   selector `gitops.enterprise/cluster=<cluster>,gitops.enterprise/component=application`

The selector intentionally targets only business application Applications (project
`applications`). Platform Applications are reconciled automatically by Argo CD and are
admin-only.

### Jenkins prerequisites (GitOps pipeline)

- Agent labelled `argocd-cli` with: `git`, `kustomize` v5 (standalone, supports exec
  plugins), `ksops` v4.5.1, `argocd` CLI, and optionally `sops` CLI for secret editing.
  `kubectl kustomize` is not sufficient because KSOPS needs `--enable-exec`.
- Jenkins *Secret file* credential `sops-age-key` containing the SOPS age private key
  (`~/.config/sops/age/keys.txt` contents). `Jenkinsfile` exports it as `SOPS_AGE_KEY_FILE`
  during validation. Store the same private key in AWS Secrets Manager
  (`gitops/sys-dev/sops-age`) for Argo CD.
- Global environment variable `ARGOCD_SERVER` (e.g. `argocd.example.com`).
- Secret text credential `argocd-sync-token` — an Argo CD API token for local account
  `jenkins`.

The local account and role are defined in `bootstrap/argocd/values.yaml`:
`accounts.jenkins: apiKey` and RBAC role `ci` limited to the `applications` project.
Generate a token once SSO admin access is working:

```bash
argocd login argocd.example.com --sso
argocd account generate-token --account jenkins
```

Store the output in Jenkins as `argocd-sync-token`.

## Application repository pipeline

Copy `ci/jenkins/Jenkinsfile.app` to each application source repository and adjust:

- `APP_NAME` (must match `apps/<app>`)
- `AWS_REGION` and `ECR_REGISTRY`
- `GITOPS_REPO` (replace `deepeshbarod80`)
- the build/test stage

Required Jenkins credentials:

| Credential ID | Type | Purpose |
|---|---|---|
| `jenkins-gitops-github-token` | Secret text | GitHub PAT / app token with contents:write on this repo |
| `argocd-sync-token` (optional) | Secret text | only if `TRIGGER_ARGOCD_SYNC` parameter is enabled |

The Jenkins agent needs AWS permissions to push to ECR (instance role preferred). If the
agent is outside AWS, configure AWS credentials in Jenkins.

Pipeline flow:

```text
build/test -> docker build & push to ECR (tag = commit SHA prefix)
            -> clone gitops repo at branch matching app branch
            -> ./ci/scripts/update-image-tag.sh <app> <branch> <tag> <ecr-repo>
            -> commit + push to same branch
            -> Argo CD auto-sync (periodic poll) or explicit sync stage
```

Branch mapping:

| App repo branch | GitOps branch | Clusters updated |
|---|---|---|
| `develop` | `develop` | sys-dev |
| `preview` | `preview` | pdx-preview |
| `master` | `master` | sys-prod, fra-prod, pdx-prod |

`update-image-tag.sh` edits `apps/<app>/overlays/<cluster>/kustomization.yaml`, setting
`images[0].newName` (ECR repository) and `images[0].newTag`.

### Manually updating a tag

```bash
./ci/scripts/update-image-tag.sh geocentric develop 1.4.2
./ci/scripts/update-image-tag.sh geocentric master 1.4.2 123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/geocentric
```

### Branch protection

If `preview`/`master` are protected, Jenkins direct push is rejected. Options:

- give the bot account bypass permission (least preferred), or
- change the promote stage to push a branch and open a PR via GitHub API (recommended for
  production approvals).

### Optional: Argo CD webhook

Auto-sync polls Git every `timeout.reconciliation` (180s configured). For faster sync,
configure a GitHub webhook to the Argo CD server `/api/webhook` endpoint (requires
configuring the webhook secret in `argocd-secret`), or keep the Jenkins sync stage.
