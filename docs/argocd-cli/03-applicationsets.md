# ApplicationSets (`argocd appset`)

> **Version note:** `argocd appset` was added in newer Argo CD releases (2.10+/3.x)
> and is **not present in CLI v2.4.7**. This repo targets Argo CD v3.6.6, so the
> command tree below applies to the hub. On older CLIs, manage ApplicationSets with
> `kubectl` (shown at the end).

This repo defines one ApplicationSet, `cluster-roots`, in
`bootstrap/root-appset.yaml`. It uses a list generator to create one app-of-apps root
per cluster:

| ApplicationSet | Generator | Roots created |
|---|---|---|
| `cluster-roots` | list (`cluster`, `branch`) | `root-sys-dev`@`develop`, `root-pdx-preview`@`preview`, `root-sys-prod`@`master`, `root-fra-prod`@`master`, `root-pdx-prod`@`master` |

Each root then syncs `clusters/<cluster>/apps` from its branch, creating the child
Applications (`<cluster>-*`) for platform add-ons and business apps.

## Commands

```bash
# List ApplicationSets
argocd appset list
argocd appset list -o yaml
argocd appset list -l gitops.enterprise/component=app-of-apps

# Get one ApplicationSet (spec, status, generators)
argocd appset get cluster-roots
argocd appset get cluster-roots -o yaml

# Render the Applications an ApplicationSet would generate, without applying
argocd appset generate bootstrap/root-appset.yaml
argocd appset generate bootstrap/root-appset.yaml --dry-run

# Generate/preview for a live ApplicationSet
argocd appset generate --from-appset cluster-roots

# Create an ApplicationSet from a file
argocd appset create bootstrap/root-appset.yaml

# Delete an ApplicationSet
argocd appset delete cluster-roots
argocd appset delete cluster-roots --cascade=false   # keep generated Applications
```

Typical flags: `-o wide|json|yaml`, `-l/--selector`, `-n/--namespace` (default
`argocd`), `--cascade` on delete, `--dry-run`/`--validate` on create/generate
(depending on version).

> Deleting `cluster-roots` with cascade removes the five `root-*` Applications. Child
> Applications may be pruned depending on finalizers. Do not delete the root
> ApplicationSet unless you intend to tear down the app-of-apps hierarchy — during
> hub disaster recovery you re-apply `bootstrap/root-appset.yaml`.

## Inspecting the resulting Applications

```bash
# The five root apps-of-apps
argocd app list -l gitops.enterprise/component=app-of-apps
argocd app get root-sys-dev

# Children of one cluster
argocd app list -l gitops.enterprise/cluster=sys-prod
```

If a new cluster is added to the list generator, the ApplicationSet creates a new
`root-<cluster>` once the manifest change is applied to the hub
(`kubectl --context sys-dev apply -f bootstrap/root-appset.yaml`).

## `kubectl` alternative (works with any Argo CD version)

```bash
kubectl --context sys-dev -n argocd get applicationsets
kubectl --context sys-dev -n argocd get applicationset cluster-roots -o yaml
kubectl --context sys-dev -n argocd describe applicationset cluster-roots
kubectl --context sys-dev -n argocd get applicationset cluster-roots \
  -o jsonpath='{.status.conditions}' | jq

# Re-apply from Git after changes to bootstrap/root-appset.yaml
kubectl --context sys-dev apply -f bootstrap/root-appset.yaml

# Trigger a refresh of generated apps
kubectl --context sys-dev -n argocd annotate applicationset cluster-roots \
  argocd.argoproj.io/refresh=normal --overwrite
```

ApplicationSet controller logs:

```bash
kubectl --context sys-dev -n argocd logs deploy/argocd-applicationset-controller --tail=100
```

Related: [`docs/architecture.md`](../architecture.md) shows the app-of-apps hierarchy.
