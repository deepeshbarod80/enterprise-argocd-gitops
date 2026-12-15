# Enterprise workflows and runbook recipes

End-to-end CLI recipes for operating this repository. All commands assume a CLI logged
in to the hub (`sys-dev`) and:

```bash
export ARGOCD_SERVER=argocd.example.com
export ARGOCD_OPTS="--grpc-web"           # behind internal ALB/Ingress
alias ac='argocd'                         # shorthand for examples below
```

Cluster/branch mapping reminder:

| Cluster | Branch | Destination name |
|---|---|---|
| `sys-dev` (hub) | `develop` | `in-cluster` |
| `pdx-preview` | `preview` | `pdx-preview` |
| `sys-prod` | `master` | `sys-prod` |
| `fra-prod` | `master` | `fra-prod` |
| `pdx-prod` | `master` | `pdx-prod` |

## 1. Daily health check

```bash
# All apps across all clusters (expect Synced/Healthy)
argocd app list

# Non-healthy apps only
argocd app list -o json | jq -r '
  .[] | select(.status.sync.status != "Synced" or .status.health.status != "Healthy")
  | [.metadata.name, .status.sync.status, .status.health.status] | @tsv'

# Root apps-of-apps
argocd app list -l gitops.enterprise/component=app-of-apps

# Platform add-ons on a cluster
argocd app list -l gitops.enterprise/cluster=sys-prod,gitops.enterprise/component=platform

# Cluster connectivity
argocd cluster list -o wide
```

## 2. Inspect an app end-to-end

```bash
APP=sys-prod-app-heliocentric

argocd app get "$APP" --refresh
argocd app diff "$APP"
argocd app resources "$APP" --tree
argocd app logs "$APP" --tail 100
argocd app get "$APP" --show-operation
```

For controller/rendering issues (not pod logs):

```bash
kubectl --context sys-dev -n argocd logs deploy/argocd-application-controller --tail=100
kubectl --context sys-dev -n argocd logs deploy/argocd-repo-server --tail=100
```

## 3. Sync a cluster's business applications (CI pattern)

This mirrors `ci/scripts/argocd-sync.sh` (used by Jenkins).

```bash
SELECTOR="gitops.enterprise/cluster=sys-prod,gitops.enterprise/component=application"

argocd app diff -l "$SELECTOR" || true
argocd app sync -l "$SELECTOR" --prune --timeout 600
argocd app wait -l "$SELECTOR" --sync --health --timeout 900
```

Or simply run the script with token auth:

```bash
export ARGOCD_SERVER=argocd.example.com
export ARGOCD_AUTH_TOKEN="$(cat /path/to/protected/token)"   # never commit
export ARGOCD_INSECURE=false
./ci/scripts/argocd-sync.sh diff sys-prod
./ci/scripts/argocd-sync.sh sync sys-prod
```

## 4. Change and promotion flow (`develop` → `preview` → `master`)

Argo CD auto-syncs every branch/Application mapping, so the workflow is Git-based:

```bash
# 1. Make manifest change on develop (apps/... overlay or platform/... values)
# 2. Validate locally
./ci/scripts/validate.sh

# 3. Review what sys-dev will render/diff (once pushed to develop)
argocd app diff sys-dev-app-geocentric --refresh

# 4. Promote develop → preview → master via PR/merge
git checkout preview && git merge --ff-only develop && git push origin preview
git checkout master  && git merge --ff-only preview && git push origin master

# 5. Watch reconciliation on prod clusters (no manual sync normally required)
for c in sys-prod fra-prod pdx-prod; do
  argocd app list -l "gitops.enterprise/cluster=$c,gitops.enterprise/component=application"
done

# 6. If a prod app is OutOfSync despite the merge (e.g. failed previous sync), force:
argocd app sync -l gitops.enterprise/cluster=sys-prod,gitops.enterprise/component=application \
  --prune --timeout 600
argocd app wait -l gitops.enterprise/cluster=sys-prod,gitops.enterprise/component=application \
  --sync --health --timeout 900
```

Application changes (adding/removing an app) land under `clusters/<cluster>/apps/` and
are picked up by the root app-of-apps:

```bash
# Add a new child Application file, push, then check the root
argocd app get root-sys-prod --refresh
argocd app sync root-sys-prod --prune    # only if auto-sync did not pick it up
argocd app list -l gitops.enterprise/cluster=sys-prod
```

See [`docs/branch-and-promotion.md`](../branch-and-promotion.md) and
[`docs/onboarding-an-app.md`](../onboarding-an-app.md).

## 5. Secrets: KSOPS / ESO operations

```bash
# Force repo-server to re-render after secret rotation or KSOPS image update
argocd app get sys-dev-app-geocentric --hard-refresh
argocd app manifests sys-dev-app-geocentric | sed -n '1,60p'   # avoid logging secret values

# Restart repo-server after argocd-sops-age Secret changes
kubectl --context sys-dev -n argocd rollout restart deploy/argocd-repo-server
argocd app sync -l gitops.enterprise/cluster=sys-dev,gitops.enterprise/component=application

# Verify ESO sync and secret existence
kubectl --context sys-dev -n argocd get externalsecret argocd-sops-age-sync
kubectl --context sys-dev -n argocd get secret argocd-sops-age
```

Full procedures: [`docs/sops-encryption.md`](../sops-encryption.md),
[`docs/secrets-aws-secrets-manager.md`](../secrets-aws-secrets-manager.md).

## 6. Rollback (temporary vs durable)

```bash
# Temporary CLI rollback (auto-sync/selfHeal will reconcile back to Git)
argocd app history sys-prod-app-geocentric
argocd app rollback sys-prod-app-geocentric <HISTORY-ID>

# Durable rollback: revert in Git on the branch for that cluster
git revert <bad-commit>
git push origin master
argocd app diff sys-prod-app-geocentric --refresh
argocd app sync sys-prod-app-geocentric --prune
```

For an emergency freeze while investigating:

```bash
# Temporarily disable automated sync on one Application (revert later / via Git)
argocd app patch sys-prod-app-heliocentric --type merge \
  --patch '{"spec":{"syncPolicy":{"automated":null}}}'

# ... investigate / hotfix in Git ...
# Re-enable (or let the Git manifest restore it via root sync)
argocd app patch sys-prod-app-heliocentric --type merge \
  --patch '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
```

## 7. Production change freeze with sync windows

```bash
# Deny syncs for prod clusters during a freeze window (example: weekend)
argocd proj windows add applications \
  --kind deny --schedule "0 22 * * 5" --duration 48h \
  --time-zone "Australia/Sydney" \
  --clusters "sys-prod,fra-prod,pdx-prod" \
  --namespaces "*" --applications "*"

argocd proj windows list applications
# Remove the window when the freeze ends (find the ID from list)
argocd proj windows delete applications <WINDOW-ID>
```

Remember sync windows are project-level; the `applications` project covers business
apps only. Repeat for `platform` if platform changes must also be frozen.

## 8. Jenkins / automation token rotation

```bash
# As an admin (argocd-admins / platform-sre SSO session)
argocd account get --account jenkins
argocd account generate-token --account jenkins --expires-in 8760h
# Store the output only in Jenkins credentials (argocd-sync-token)

# List/revoke old tokens
argocd account list            # token IDs may be visible in account details/UI
argocd account delete-token --account jenkins <token-id>

# Verify the Jenkins account can still sync
argocd login "$ARGOCD_SERVER" --auth-token "$NEW_TOKEN" --grpc-web
argocd account can-i sync applications 'applications/*'
argocd app list -l gitops.enterprise/component=application
```

## 9. Access/RBAC troubleshooting

```bash
# What groups/claims did the logged-in SSO user get?
argocd account get-user-info

# Test effective permissions (server-side RBAC, argocd-rbac-cm)
argocd account can-i sync applications '*'
argocd admin settings rbac can role:developer sync applications 'applications/*'
argocd admin settings rbac can role:developer delete applications 'applications/*'
argocd admin settings rbac validate -n argocd --context sys-dev
argocd admin settings validate --group accounts -n argocd --context sys-dev
```

Expected mappings from `bootstrap/argocd/values.yaml`: `argocd-admins` and
`platform-sre` → `role:admin`; `developers` → `role:developer`; `jenkins` → `role:ci`;
default for authenticated users → `role:readonly`.

If a user sees `permission denied`, check the `groups` claim returned by IAM Identity
Center/Dex (`docs/authentication-dex-aws-sso.md`), then re-run `rbac can`.

## 10. Hub disaster recovery / rebuild verification

```bash
# 1. Bootstrap Argo CD and root ApplicationSet from Git
HUB_CONTEXT=sys-dev ./bootstrap/argocd/install.sh

# 2. Re-register spokes
HUB_CONTEXT=sys-dev ./bootstrap/register-clusters.sh

# 3. Verify clusters and roots
argocd cluster list -o wide
argocd app list -l gitops.enterprise/component=app-of-apps
argocd app get root-sys-dev

# 4. Follow all apps to Synced/Healthy
argocd app list
argocd app wait -l gitops.enterprise/component=application --sync --health --timeout 900
```

Optional supplementary backup/restore of non-Git hub state:

```bash
argocd admin export -n argocd --context sys-dev -o /tmp/argocd-export.yaml
chmod 600 /tmp/argocd-export.yaml
# ... after recovery ...
argocd admin import -n argocd --context sys-dev /tmp/argocd-export.yaml --dry-run
argocd admin import -n argocd --context sys-dev /tmp/argocd-export.yaml
```

## 11. Troubleshooting matrix

| Symptom | First CLI checks | Likely cause / fix |
|---|---|---|
| `ComparisonError` on app | `argocd app get <app>`, `argocd app diff <app>`, `argocd app manifests <app>` | Kustomize/KSOPS render failure; check repo-server logs and SOPS age key |
| `OutOfSync` persists | `argocd app diff <app> --refresh`; check `app resources --orphaned` | Drift blocked by webhook, immutable field, or sync window |
| `Degraded` / `Progressing` stuck | `argocd app resources <app> --tree`; `argocd app logs <app>` | Pod/PVC/image pull issue; check EBS CSI/gp3 and ECR permissions |
| `SyncError` after retries | `argocd app get <app> --show-operation`; `argocd app sync <app>` | Transient failure; `argocd app terminate-op <app>` for stuck op |
| Destination cluster `Failed` | `argocd cluster get <cluster>` | Token expired/network; re-run `bootstrap/register-clusters.sh` |
| `permission denied` | `argocd account get-user-info`, `argocd account can-i ...` | Missing IAM Identity Center group or RBAC policy mismatch |
| Root app not creating children | `argocd app get root-<cluster>`; check `clusters/<cluster>/apps/` on branch | Wrong branch/path mapping; manual sync root |
| Root/child Application stuck in sync wave | `argocd app get <app> --show-operation`; inspect sync-wave annotations (`0`, `1`, `2`) | Earlier-wave platform app unhealthy; fix ESO/monitoring first |
| Secret decrypt error | `kubectl --context sys-dev -n argocd logs deploy/argocd-repo-server`; check `argocd-sops-age` | Age key mismatch/ESO not syncing; run `sops updatekeys` |
