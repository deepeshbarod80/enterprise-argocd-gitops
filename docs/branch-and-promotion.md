# Branch strategy and promotion

## Mapping

| Branch | Cluster(s) | AWS region(s) |
|---|---|---|
| `develop` | `sys-dev` (hub) | ap-southeast-2 |
| `preview` | `pdx-preview` | us-west-2 |
| `master` | `sys-prod`, `fra-prod`, `pdx-prod` | ap-southeast-2, eu-central-1, us-west-2 |

The branch mapping is encoded in two places:

1. `bootstrap/root-appset.yaml` — each root Application's `targetRevision` and source path.
2. `ci/scripts/update-image-tag.sh` — which overlays Jenkins updates for a branch.

## Same application code in all environments

- `apps/<app>/base` is the shared application definition.
- `apps/<app>/overlays/<cluster>` only changes environment-specific values:
  replica count, CPU/memory requests/limits, image tag/repository and the AWS Secrets
  Manager key path.
- The tree itself is identical on `develop`, `preview` and `master`. A cluster reconciles
  the branch assigned to it; it does not merge environments through long-lived forks.

## Promotion flow

```text
feature branch -> PR -> develop (sys-dev)
  validate + merge
develop -> PR -> preview (pdx-preview)
  validate + merge
preview -> PR -> master (sys-prod, fra-prod, pdx-prod)
  validate + merge
```

Recommended branch protection:

- Require pull request reviews and status checks (`./ci/scripts/validate.sh`) on all three
  branches. Protect `master` most strictly (e.g., 2 approvals, restrict who can push).
- Do not force-push or delete protected branches.
- Jenkins app pipelines push tag-bump commits to the branch matching the app branch. If
  branch protection blocks direct pushes, use a dedicated bot/service account with bypass
  permission or have Jenkins open a PR (recommended for `preview` and `master`).

## Image-tag promotion by Jenkins

Application source repos use `ci/jenkins/Jenkinsfile.app`:

1. build/test app
2. build and push image to ECR (tag = commit SHA prefix)
3. clone this repo on the matching branch and run
   `./ci/scripts/update-image-tag.sh <app> <branch> <tag> <ecr-repo>`
4. commit and push; Argo CD auto-syncs (or the pipeline can trigger a sync/wait)

Example:

```bash
./ci/scripts/update-image-tag.sh geocentric master 4f2a9c1d \
  123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/geocentric
```

This updates `apps/geocentric/overlays/{sys-prod,fra-prod,pdx-prod}/kustomization.yaml`.

## Rollback

- Preferred: `git revert <commit>` on the affected branch; Argo CD self-heals back.
- Emergency: use Argo CD UI/CLI "Rollback" to the previous revision (auto-sync will
  then remain at the Git state, so follow up with a git revert to keep Git and cluster in sync).
- Never edit resources directly in the cluster for application workloads; Argo CD self-heal
  will revert manual changes.

## Branch naming note

The requirement uses `master` for production. If GitHub organization defaults to `main`,
either create `master` as specified in `bootstrap/root-appset.yaml` / scripts, or update
all references consistently (`root-appset.yaml`, `update-image-tag.sh`, `Jenkinsfile`,
`Jenkinsfile.app`, docs).
