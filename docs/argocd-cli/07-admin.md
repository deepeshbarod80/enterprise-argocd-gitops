# Administration (`argocd admin`)

Covers: `admin export`, `admin import`, `admin dashboard`, `admin app`, `admin cluster`,
`admin proj`, `admin repo`, `admin settings`, `admin notifications`.

`argocd admin` commands talk **directly to Kubernetes** using your kubeconfig (they do
not need an Argo CD API login or SSO). For this repo, run them against the hub context:

```bash
export KUBECONFIG=~/.kube/config
export HUB_CONTEXT=sys-dev      # kubeconfig context for the Argo CD hub
argocd admin export -n argocd --context "$HUB_CONTEXT" > /dev/null
```

They accept kubeconfig flags (`--kubeconfig`, `--context`, `--cluster`, `--user`,
`--as`, `--as-group`, `-n/--namespace`) and can also be used with the global `--core`
flag on ordinary commands (e.g. `argocd app list --core --kube-context sys-dev`).

## Backup and restore: `admin export` / `admin import`

`admin export` dumps all Argo CD data (ConfigMaps/Secrets in the Argo CD namespace,
Applications, AppProjects, repositories, cluster secrets, etc.) as YAML.
`admin import` restores it.

```bash
# Backup the hub configuration (contains secrets — restrict permissions)
argocd admin export -n argocd --context "$HUB_CONTEXT" -o /tmp/argocd-export.yaml
chmod 600 /tmp/argocd-export.yaml
grep -E '^kind:' /tmp/argocd-export.yaml | sort | uniq -c

# Restore (use the SOPS/KSOPS repo-server image and argocd-sops-age secret first)
argocd admin import -n argocd --context "$HUB_CONTEXT" /tmp/argocd-export.yaml --dry-run
argocd admin import -n argocd --context "$HUB_CONTEXT" /tmp/argocd-export.yaml

# Restore from stdin
kubectl --context "$HUB_CONTEXT" -n argocd get ... # or:
cat /tmp/argocd-export.yaml | argocd admin import -n argocd --context "$HUB_CONTEXT" -
```

Import flags: `--dry-run`, `--prune` (delete Applications/Secrets/projects not in the
backup — **destructive**, avoid in production), `--stop-operation`,
`--verbose`, kubeconfig flags.

> **In this repository, Git + Helm + bootstrap scripts are the primary disaster
> recovery source.** `admin export` is a useful supplementary backup of non-Git state
> (cluster Secrets with spoke tokens, local account tokens, SSO cert secrets). The
> canonical hub recovery is in [`docs/runbook.md`](../runbook.md#hub-disaster-recovery):
> run `bootstrap/argocd/install.sh`, `bootstrap/register-clusters.sh`, and let the
> root ApplicationSet rebuild Applications from Git.
>
> Never commit an `admin export` file — it contains bearer tokens, repo credentials
> and client secrets.

## Local web UI: `admin dashboard`

Runs the Argo CD UI locally, reading data directly from the Kubernetes API (no
`argocd-server` deployment needed; useful if the hub server or Ingress is down):

```bash
argocd admin dashboard -n argocd --context "$HUB_CONTEXT" --port 8080
# open http://localhost:8080
```

Flags: `--port` (default `8080`), `--address` (default `localhost`), `--kubeconfig`,
`--context`, `-n/--namespace`. Note: this dashboard is unauthenticated locally — bind to
localhost only.

## `argocd admin app`

```bash
# Generate an Application manifest understood by the admin commands/declarative setup
argocd admin app generate-spec sys-dev-app-geocentric \
  --repo https://github.com/deepeshbarod80/enterprise-argocd-gitops.git \
  --path apps/geocentric/overlays/sys-dev \
  --revision develop \
  --dest-name in-cluster \
  --dest-namespace geocentric \
  --auto-prune \
  --output yaml

# Reconcile all apps and write a summary (useful for dry-run audits)
argocd admin app get-reconcile-results -n argocd --context "$HUB_CONTEXT" \
  --refresh --o yaml
```

`generate-spec` shares most flags with `argocd app create` (`--repo`, `--path`,
`--revision`, `--dest-name`, `--dest-namespace`, `--dest-server`, `--project`,
`--sync-policy`, `--auto-prune`, `--self-heal`, `--sync-option`, `--helm-*`,
`--kustomize-*`, `--output`).

## `argocd admin proj`

```bash
# Generate an AppProject manifest from flags
argocd admin proj generate-spec applications \
  --description "Business applications" \
  --src https://github.com/deepeshbarod80/enterprise-argocd-gitops.git \
  --dest '*,geocentric' \
  --allow-namespaced-resource '*/*' \
  --output yaml
```

Useful for diffing against `bootstrap/argocd/projects.yaml` before applying.

## `argocd admin repo`

```bash
# Generate a repository Secret manifest (includes credentials — secure it)
argocd admin repo generate-spec https://github.com/deepeshbarod80/enterprise-argocd-gitops.git \
  --type git --username git --password "$GITHUB_PAT" \
  --output yaml > /tmp/repo-secret.yaml
chmod 600 /tmp/repo-secret.yaml
kubectl --context "$HUB_CONTEXT" -n argocd apply -f /tmp/repo-secret.yaml
rm -f /tmp/repo-secret.yaml
```

## `argocd admin cluster`

See [`04-clusters.md`](04-clusters.md) for full details:

```bash
argocd admin cluster generate-spec <kube-context> --name sys-prod --output yaml
argocd admin cluster kubeconfig <cluster-url> <output-path>
argocd admin cluster namespaces
argocd admin cluster shards
argocd admin cluster stats
```

## `argocd admin settings`

Validate and troubleshoot Argo CD settings (`argocd-cm`, `argocd-rbac-cm`, repo
settings, resource overrides) directly from the cluster.

```bash
# Validate all settings (or restrict with --group accounts|general|kustomize|plugins|repositories|resource-overrides)
argocd admin settings validate -n argocd --context "$HUB_CONTEXT"
argocd admin settings validate --group repositories --context "$HUB_CONTEXT" -n argocd

# Validate RBAC policy (local file or --argocd-cm-path)
argocd admin settings rbac validate --policy-file /tmp/rbac-policy.csv
argocd admin settings rbac validate -n argocd --context "$HUB_CONTEXT"

# Test whether a subject/role can perform an action (uses cluster argocd-rbac-cm)
argocd admin settings rbac can role:developer sync applications 'applications/*'
argocd admin settings rbac can jenkins get applications 'applications/*'
argocd admin settings rbac can role:ci delete applications 'applications/*'

# Resource override troubleshooting: health, diff ignores and actions
argocd admin settings resource-overrides health /tmp/deploy.yaml
argocd admin settings resource-overrides ignore-differences /tmp/deploy.yaml
argocd admin settings resource-overrides list-actions /tmp/deploy.yaml
argocd admin settings resource-overrides run-action /tmp/deploy.yaml restart
```

`list-actions` takes a resource YAML file path and prints available Lua actions
(example: `argocd admin settings resource-overrides list-actions /tmp/deploy.yaml
--argocd-cm-path ./argocd-cm.yaml`).

`rbac validate` flags include `--policy-file`, `--argocd-cm-path`,
`--argocd-secret-path`. Use this after editing the `configs.rbac.policy.csv` block in
`bootstrap/argocd/values.yaml` to catch policy syntax errors before `helm upgrade`.

## `argocd admin notifications`

Subcommands `template` and `trigger` manage notification templates/triggers when Argo
CD Notifications is installed (not part of the current `bootstrap/argocd/values.yaml`
baseline; install `argocd-notifications` separately if needed).

```bash
argocd admin notifications template --help
argocd admin notifications trigger --help
```

## Reconcile/testing checklist after admin changes

```bash
# 1. Validate settings and RBAC locally against the cluster
argocd admin settings validate -n argocd --context "$HUB_CONTEXT"
argocd admin settings rbac validate -n argocd --context "$HUB_CONTEXT"

# 2. Confirm hub pod health via kubectl
kubectl --context "$HUB_CONTEXT" -n argocd get pods
kubectl --context "$HUB_CONTEXT" -n argocd logs deploy/argocd-application-controller --tail=100

# 3. Check apps via API server
argocd app list
```
