# Argo CD CLI command reference

This directory documents the `argocd` CLI commands used to operate the
**enterprise-argocd-gitops** Argo CD hub on `sys-dev` and its four spoke clusters
(`pdx-preview`, `sys-prod`, `fra-prod`, `pdx-prod`).

The documentation is organised by command category so each guide can be read on its own.

| # | Guide | Command categories covered |
|---|---|---|
| 1 | [Authentication, context and accounts](01-auth-context-accounts.md) | `login`, `logout`, `relogin`, `context`, `account`, `version`, `completion` |
| 2 | [Applications](02-applications.md) | `argocd app` — list, get, diff, sync, wait, logs, manifests, resources, actions, set/unset, patch, rollback, history, create, edit, delete |
| 3 | [ApplicationSets](03-applicationsets.md) | `argocd appset` (Argo CD 2.10+/3.x) and the `kubectl` alternative for `cluster-roots` |
| 4 | [Clusters](04-clusters.md) | `argocd cluster` and `argocd admin cluster` |
| 5 | [Repositories, certificates and GPG](05-repositories-certs-gpg.md) | `repo`, `repocreds`, `cert`, `gpg` |
| 6 | [Projects](06-projects.md) | `argocd proj` — sources, destinations, roles, tokens, sync windows, resource allow/deny lists, orphaned ignores, signature keys |
| 7 | [Administration](07-admin.md) | `argocd admin` — export/import, local dashboard, settings validation, notifications |
| 8 | [Enterprise workflows and runbooks](08-enterprise-workflows.md) | Repo-specific recipes: day-2 sync, promotion checks, rollback, sync windows, disaster recovery, Jenkins tokens |
| 9 | [Cheat sheet](09-cheatsheet.md) | One-page quick reference |

## Version note

- This repository targets **Argo CD v3.6.6** (Helm chart `argo/argo-cd` `10.20.12`,
  see `bootstrap/argocd/values.yaml`) and KSOPS `v4.5.1`.
- Commands in these guides were cross-checked against a local Argo CD CLI
  **v2.4.7**. Newer commands/options are marked **Argo CD 2.10+ / 3.x** and may not
  exist on older CLI binaries. Match your CLI to the server version where possible
  (`argocd version --client` vs `argocd version`).

## Install and configure the CLI

```bash
# Linux/macOS binary matching the server version (example: v3.6.6)
curl -sSL -o argocd \
  https://github.com/argoproj/argo-cd/releases/download/v3.6.6/argocd-linux-amd64
sudo install -m 0755 argocd /usr/local/bin/argocd
argocd version --client
```

If the Argo CD UI is not yet exposed through the internal ALB/Ingress, use a local
port-forward from the hub kubeconfig context:

```bash
kubectl --context sys-dev -n argocd port-forward svc/argocd-server 8080:80
# In another terminal:
argocd login localhost:8080 --plaintext --insecure
```

## Global flags (apply to almost every command)

| Flag | Purpose |
|---|---|
| `--server` | Argo CD server address (or `ARGOCD_SERVER`) |
| `--auth-token` | API token (or `ARGOCD_AUTH_TOKEN`); used by Jenkins in `ci/scripts/argocd-sync.sh` |
| `--grpc-web` | Use gRPC-web; **required behind ALB/Ingress or proxies that do not support HTTP/2** |
| `--insecure` | Skip server certificate/domain verification (self-signed endpoints) |
| `--plaintext` | Disable TLS (local port-forward only) |
| `--core` | Talk directly to Kubernetes using kubeconfig instead of the Argo CD API server |
| `--kube-context` | kubeconfig context used with `--core` / admin commands |
| `--config` | CLI config file (default `~/.config/argocd/config`) |
| `--port-forward` | Connect via a random local port-forward to `argocd-server` |
| `--port-forward-namespace` | Namespace for port-forwarding (default `argocd`) |
| `--loglevel` / `--logformat` | `debug\|info\|warn\|error`, `text\|json` |
| `-H, --header` | Extra HTTP header for API requests |

Repo-specific conventions used in all examples:

```bash
export ARGOCD_SERVER=argocd.example.com     # replace with your real host
export ARGOCD_OPTS="--grpc-web"             # behind internal ALB/Ingress
```

Applications for **all five clusters** are managed by the hub and therefore visible
from a single CLI session connected to the `sys-dev` hub. Use labels to scope commands:

| Label | Values |
|---|---|
| `gitops.enterprise/component` | `app-of-apps`, `platform`, `application` |
| `gitops.enterprise/cluster` | `sys-dev`, `pdx-preview`, `sys-prod`, `fra-prod`, `pdx-prod` |
| `gitops.enterprise/app` | `geocentric`, `heliocentric`, `heliocentric-no-pluto` |

## Command tree at a glance

```text
argocd
├── account        list, get, can-i, generate-token, delete-token, update-password, get-user-info
├── admin          export, import, dashboard, app, cluster, proj, repo, settings, notifications
├── app            list, get, diff, sync, wait, logs, manifests, resources, actions,
│                  set, unset, patch, patch-resource, delete-resource, rollback,
│                  history, create, edit, delete, terminate-op
├── appset         list, get, create, delete, generate, init        (Argo CD 2.10+/3.x)
├── cert           add-tls, add-ssh, list, rm
├── cluster        add, get, list, rm, rotate-auth
├── completion     bash, zsh, fish, powershell
├── context        switch/delete CLI contexts (alias: ctx)
├── gpg            add, get, list, rm
├── login / logout / relogin
├── proj           create, get, list, set, edit, delete, add/remove-source,
│                  add/remove-destination, role, windows, allow/deny-*-resource,
│                  add/remove-orphaned-ignore, add/remove-signature-key
├── repo           add, get, list, rm
├── repocreds      add, list, rm
└── version
```

## Safety rules in this repository

- **Git is the source of truth.** Every Application has `selfHeal: true` and
  `prune: true`; manual CLI mutations (`app set`, `patch-resource`, `delete-resource`,
  `rollback`, `edit`) are overwritten by the controller unless the same change is made
  in Git. Prefer Git changes and promotion branches (`develop` → `preview` → `master`).
- **Do not commit plaintext secrets.** KSOPS decrypts `secret.enc.yaml` in the
  repo-server; edit secrets with `./scripts/sops-edit.sh <file.enc.yaml>`.
- **Production impact.** `argocd app sync --prune` deletes resources absent from Git.
  Review `argocd app diff` first, and use sync windows for change freezes.

See also: [`docs/runbook.md`](../runbook.md), [`docs/branch-and-promotion.md`](../branch-and-promotion.md),
[`docs/onboarding-an-app.md`](../onboarding-an-app.md).
