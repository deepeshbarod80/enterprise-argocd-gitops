# Onboarding a new application

This repository ships three applications: `geocentric`, `heliocentric` and
`heliocentric-no-pluto`. To add another application:

## 1. Add the application manifests

Create `apps/<app>/base/` containing:

- `deployment.yaml` (with `envFrom` referencing `<app>-secret`, and optionally an exporter
  sidecar)
- `service.yaml` (`ClusterIP`)
- `metrics-service.yaml` and `servicemonitor.yaml` (label `release: kube-prometheus-stack`)
- no plaintext Secret in base; per-cluster secrets are SOPS-encrypted overlay files
- `kustomization.yaml` listing all resources

## 2. Add overlays for all five clusters

For each of `sys-dev`, `pdx-preview`, `sys-prod`, `fra-prod`, `pdx-prod`, create
`apps/<app>/overlays/<cluster>/`:

- `kustomization.yaml` (namespace, replicas, image name/tag, `generators: [secret-generator.yaml]`)
- `patch-resources.yaml` (CPU/memory requests and limits by tier)
- `secret.enc.yaml` — SOPS-encrypted Secret `<app>-secret` with keys `api-key`,
  `database-password` (create with `./scripts/sops-encrypt.sh`, see `docs/sops-encryption.md`)
- `secret-generator.yaml` — KSOPS generator pointing at `./secret.enc.yaml`

Copy an existing app overlay and adjust names/namespaces. Keep `images[0].newTag` updated
by Jenkins via `ci/scripts/update-image-tag.sh`.

## 3. Add Application manifests to every cluster

In each `clusters/<cluster>/apps/`, add `app-<app>.yaml` modeled on
`app-geocentric.yaml`:

- labels `gitops.enterprise/cluster: <cluster>`, `gitops.enterprise/component: application`,
  `gitops.enterprise/app: <app>`
- annotation `argocd.argoproj.io/sync-wave: "2"`
- `project: applications`
- source path `apps/<app>/overlays/<cluster>` and `targetRevision` matching the cluster branch
- `destination.name` = cluster destination, namespace = app namespace
- `syncPolicy.automated` with `prune: true`, `selfHeal: true`

If the app uses a new namespace, add it to `AppProject applications` destinations in
`bootstrap/argocd/projects.yaml` and re-apply the AppProject on the hub.

## 4. Encrypt application secrets with SOPS

Create the per-cluster `secret.enc.yaml` files with placeholder or real values and
replace them via `./scripts/sops-edit.sh`:
see `docs/sops-encryption.md` for the format and scripts.

## 5. Configure the application repo Jenkins pipeline

Copy `ci/jenkins/Jenkinsfile.app`, set `APP_NAME=<app>`, ECR registry/region and
`GITOPS_REPO`, and ensure the ECR repository exists and node instance role can pull it.

## 6. Validate and promote

```bash
./ci/scripts/validate.sh
git checkout -b add-<app>
git add apps/<app> clusters/*/apps/app-<app>.yaml
git commit -m "feat(gitops): onboard <app>"
# open PR to develop; after merge promote develop -> preview -> master
```

Argo CD auto-discovers the new child Application on the next root sync (selfHeal) or on
the Jenkins sync stage.
