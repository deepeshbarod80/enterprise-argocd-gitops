# Projects (`argocd proj`)

Covers all `argocd proj` subcommands: project lifecycle, sources, destinations,
resource allow/deny lists, roles and tokens, sync windows, orphaned ignores and
signature keys.

This repo defines two AppProjects in `bootstrap/argocd/projects.yaml`:

| Project | Purpose | Source repos | Destinations |
|---|---|---|---|
| `platform` | Platform add-ons and app-of-apps roots | GitOps repo + ESO/Prometheus/Elastic/Fluent Helm repos | `*` servers, namespaces `argocd`, `external-secrets`, `monitoring`, `logging`, `elastic-system`, `kube-system`; cluster-scoped `*/*` allowed |
| `applications` | Business apps (`geocentric`, `heliocentric`, `heliocentric-no-pluto`) | GitOps repo only | `*` servers, namespaces `geocentric`, `heliocentric`, `heliocentric-no-pluto`; **no cluster-scoped resources** |

The projects are applied at bootstrap by `bootstrap/argocd/install.sh` using
`kubectl apply -f bootstrap/argocd/projects.yaml`. Changes to project policy should be
made in that file before/at bootstrap, or via the CLI for immediate inspection/testing.
Note: because `install.sh` does not continuously reconcile AppProjects, CLI edits
persist until the next bootstrap apply; keep the YAML in sync.

## Read and inspect

```bash
argocd proj list
argocd proj get platform
argocd proj get applications -o yaml
argocd proj get applications -o json | jq '.spec'
```

## Create / update / delete

```bash
# Create/update from a single-project manifest file
argocd proj create -f /tmp/project-applications.yaml --upsert
# For the repo's multi-document bootstrap/argocd/projects.yaml, use kubectl:
kubectl --context sys-dev apply -f bootstrap/argocd/projects.yaml

# Create from flags
argocd proj create applications \
  --description "Business applications (geocentric, heliocentric, heliocentric-no-pluto)" \
  --src https://github.com/deepeshbarod80/enterprise-argocd-gitops.git \
  --dest '*,geocentric' --dest '*,heliocentric' --dest '*,heliocentric-no-pluto' \
  --deny-cluster-resource '*/*' \
  --allow-namespaced-resource '*/*'

# Delete a project (fails/unsafe if Applications still reference it)
argocd proj delete applications
```

`create` flags: `-f/--file`, `-s/--src`, `-d/--dest` (`server-or-name,namespace`, can
repeat), `--description`, `--allow-cluster-resource`, `--deny-cluster-resource`,
`--allow-namespaced-resource`, `--deny-namespaced-resource`, `--signature-keys`,
`--orphaned-resources`, `--orphaned-resources-warn`, `--upsert`.

## Sources and destinations

```bash
# Sources
argocd proj add-source platform https://charts.external-secrets.io
argocd proj remove-source platform https://charts.external-secrets.io

# Destinations: server/name and namespace (use --name for cluster-name destinations)
argocd proj add-destination platform '*' monitoring
argocd proj add-destination applications fra-prod heliocentric --name
argocd proj remove-destination applications fra-prod heliocentric --name
```

`add-destination` usage: `argocd proj add-destination PROJECT SERVER/NAME NAMESPACE`;
`remove-destination` mirrors it. Cluster-name destinations (used by this repo's
`spec.destination.name`: `sys-dev`/`pdx-preview`/etc.) require `--name` in newer CLI.
For the wildcard `server: '*'` destinations already in `projects.yaml`, CLI syntax is
`argocd proj add-destination <project> '*' <namespace>`.

`argocd proj set` updates project-level options:

```bash
argocd proj set applications --description "Business apps" --orphaned-resources
argocd proj set applications --src https://github.com/deepeshbarod80/enterprise-argocd-gitops.git
```

## Resource allow/deny lists

```bash
# Allow a cluster-scoped resource in the platform project
argocd proj allow-cluster-resource platform '' Namespace
argocd proj deny-cluster-resource platform '' Namespace

# Allow a namespaced resource (applications project starts deny-by-default for
# namespaced resources unless explicitly allowed)
argocd proj allow-namespace-resource applications apps Deployment
argocd proj deny-namespace-resource applications '' Secret
```

Usage: `argocd proj allow-|deny-cluster-resource PROJECT GROUP KIND` (use `''` or `*`
for core/wildcards). For namespaced resources:
`argocd proj allow-|deny-namespace-resource PROJECT GROUP KIND`.
Note: in Argo CD, a namespaced resource is allowed if either the allow list is empty
(deny list default) or it appears in the allow list and not the deny list; cluster
resources are denied unless allow-listed. `applications` in this repo uses
`--allow-namespaced-resource '*/*'` equivalent (`namespaceResourceWhitelist: group '*',
kind '*'`) and empty cluster allow list (`clusterResourceWhitelist: []`).

## Project roles and tokens

Roles provide scoped credentials for CI or teams. They can be assigned JWT tokens.

```bash
# Roles
argocd proj role list applications
argocd proj role get applications ci
argocd proj role create applications ci --description "Jenkins CI"
argocd proj role delete applications ci

# Grant permissions on project objects (object is '<project>/<object>', '*' wildcard)
argocd proj role add-policy applications ci \
  --action get --object 'applications/*' --permission allow
argocd proj role add-policy applications ci \
  --action sync --object 'applications/*' --permission allow
argocd proj role add-policy applications ci \
  --action get --object 'applications' --permission allow
argocd proj role remove-policy applications ci \
  --action sync --object 'applications/*'

# Group claims bound to a project role (e.g. Dex groups from IAM Identity Center)
argocd proj role add-group applications developer argocd:developers
argocd proj role remove-group applications developer argocd:developers

# Project role JWT tokens (alternative to local account tokens)
argocd proj role create-token applications ci --expires-in 720h
argocd proj role create-token applications ci --expires-in 720h --token-only   # script output
argocd proj role list-tokens applications ci
argocd proj role delete-token applications ci <token-id>
```

> In this repo Jenkins uses the **local account** token flow (`argocd account
> generate-token --account jenkins`), with permissions defined in
> `configs.rbac.policy.csv` (`role:ci`). Project roles are an alternative for
> project-scoped tokens.

## Sync windows

Restrict when syncs are allowed per project (e.g. change freeze for production).

```bash
argocd proj windows list platform
argocd proj windows list applications

# Deny automated/manual syncs on prod clusters outside business window example
argocd proj windows add applications \
  --kind deny \
  --schedule "0 22 * * 5" \
  --duration 48h \
  --time-zone "Australia/Sydney" \
  --applications "*" \
  --clusters "sys-prod,fra-prod,pdx-prod" \
  --namespaces "*"

argocd proj windows update applications <window-id> --duration 24h
argocd proj windows disable-manual-sync applications <window-id>
argocd proj windows enable-manual-sync applications <window-id>
argocd proj windows delete applications <window-id>
```

Window flags: `--kind allow|deny`, `--schedule` (cron), `--duration` (e.g. `1h`, `48h`),
`--time-zone` (default `UTC`), `--applications`, `--clusters`, `--namespaces`
(comma-separated, wildcards allowed), `--manual-sync`.
Manual sync is still denied during a deny window unless `--manual-sync` / enabled.
Remember sync windows block syncs even for `selfHeal`; they do not stop drift detection.

## Orphaned resources ignores

Used with `--orphaned-resources` monitoring to silence expected/known orphaned objects.

```bash
argocd proj add-orphaned-ignore platform '' ServiceAccount --name argocd-manager
argocd proj remove-orphaned-ignore platform '' ServiceAccount --name argocd-manager
```

Usage: `argocd proj add-|remove-orphaned-ignore PROJECT GROUP KIND [--name pattern]`.

## Commit signature verification keys

```bash
argocd gpg add --from maintainer-public.asc
argocd proj add-signature-key applications <GPG-KEY-ID>
argocd proj remove-signature-key applications <GPG-KEY-ID>
```

Enforcing signed commits is opt-in via `spec.signatureKeys`; Argo CD verifies the
target revision's commit signature before rendering.

## Common validation checks

```bash
argocd proj get applications -o json | jq '.spec.destinations, .spec.sourceRepos'
argocd app get sys-prod-app-geocentric -o json | jq '.spec.project'
argocd account can-i sync applications 'applications/*'
```
