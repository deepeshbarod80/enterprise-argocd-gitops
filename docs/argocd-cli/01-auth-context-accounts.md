# Authentication, contexts and accounts

Covers: `argocd login`, `logout`, `relogin`, `context`, `account`, `version`, `completion`.

In this repository the hub (`sys-dev`) uses **Dex → AWS IAM Identity Center (SAML)**
for human login and **disables the local admin account** (`admin.enabled: false` in
`bootstrap/argocd/values.yaml`). Jenkins uses the local `jenkins` account
(`accounts.jenkins: apiKey` in `argocd-cm`) with an API token.

## `argocd login`

Log in and store a session/token in `~/.config/argocd/config`.

```bash
# SSO login (Dex → AWS IAM Identity Center). Opens browser or prints the URL.
argocd login "$ARGOCD_SERVER" --sso --grpc-web

# Local port-forward without TLS (bootstrap, before Ingress/ALB exists)
kubectl --context sys-dev -n argocd port-forward svc/argocd-server 8080:80
argocd login localhost:8080 --plaintext --insecure

# Token login (CI / Jenkins). Do not pass the token on shared shells/history.
argocd login "$ARGOCD_SERVER" --auth-token "$ARGOCD_AUTH_TOKEN" --grpc-web

# Username/password (only if a local account is enabled for break-glass)
# Prefer entering the password interactively; --password puts it in shell history.
argocd login "$ARGOCD_SERVER" --username admin --grpc-web
```

Common flags: `--sso`, `--sso-port` (default `8085`), `--auth-token`, `--username`,
`--password`, `--grpc-web`, `--insecure`, `--plaintext`, `--server`,
`--name` (context name, defaults to server host), `--core` (direct Kubernetes API
access), `--kube-context`.

## `argocd logout` and `argocd relogin`

```bash
argocd logout "$ARGOCD_SERVER"          # remove stored credentials for a server
argocd relogin --grpc-web               # re-authenticate current context (e.g. expired SSO)
```

`argocd relogin` refreshes an expired token for the active context; useful when a
long-running shell starts returning `token is expired`.

## `argocd context` (alias `ctx`)

Stores multiple Argo CD servers/contexts in the CLI config.

```bash
argocd context                                   # list contexts
argocd context argocd.example.com                # switch active context
argocd context --delete old-argocd.example.com   # delete a stored context
```

## `argocd account`

Manage local Argo CD accounts and test RBAC. In this repo `jenkins` is a local API
account; human users come from Dex groups (`argocd-admins`, `platform-sre`,
`developers`) mapped in `configs.rbac.policy.csv`.

```bash
argocd account list                              # list local accounts
argocd account get --account jenkins             # details/capabilities for an account
argocd account get-user-info                     # logged-in user and groups
argocd account can-i sync applications 'applications/*'
argocd account can-i get applications '*'
argocd account can-i update projects 'applications'

# Generate an API token for Jenkins (store in Jenkins credential argocd-sync-token)
argocd account generate-token --account jenkins --expires-in 8760h
# Optional stable id: --id jenkins-ci ; token shown only once

argocd account delete-token --account jenkins <token-id>
argocd account update-password
```

> RBAC notes for this repo: `role:ci` (`jenkins`) can `get`, `sync`, `logs` on
> `applications/*` and get projects/repositories/clusters. It cannot modify platform
> resources or repository credentials. `role:developer` has similar app-scoped
> permissions. Group-based rules use the `groups` claim from IAM Identity Center.

## `argocd version`

```bash
argocd version --client       # CLI version only, no server needed
argocd version                # CLI + Argo CD server version (requires login)
```

Confirm CLI/server compatibility (repo target: Argo CD v3.6.6).

## `argocd completion`

Shell completion for command/flags:

```bash
# bash
source <(argocd completion bash)
echo 'source <(argocd completion bash)' >> ~/.bashrc

# zsh
argocd completion zsh > "${fpath[1]}/_argocd"
```

## Useful environment variables

| Variable | Used by |
|---|---|
| `ARGOCD_SERVER` | CLI global `--server` default |
| `ARGOCD_AUTH_TOKEN` | CLI global `--auth-token` default; read by `ci/scripts/argocd-sync.sh` |
| `ARGOCD_OPTS` | Extra CLI flags, e.g. `--grpc-web` |
| `ARGOCD_INSECURE=true` | `ci/scripts/argocd-sync.sh` adds `--insecure` |

## Break-glass access

The local admin account is disabled in Git-managed settings
(`configs.cm.admin.enabled: false`). If SSO is broken, follow
[`docs/authentication-dex-aws-sso.md`](../authentication-dex-aws-sso.md): temporarily
enable `admin.enabled`, retrieve the initial admin password from
`argocd-initial-admin-secret`, then reconcile back to Git-managed values. Because
`selfHeal: true` is not applied to the Argo CD installation itself (Helm-managed),
this is a temporary hub-level change — revert it explicitly.
