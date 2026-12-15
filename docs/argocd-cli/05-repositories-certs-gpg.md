# Repositories, credentials, certificates and GPG

Covers: `argocd repo`, `argocd repocreds`, `argocd cert`, `argocd gpg`.

In this repo, each Application references its sources directly; platform apps use
Helm chart repositories:

| Repository URL | Used by |
|---|---|
| `https://github.com/deepeshbarod80/enterprise-argocd-gitops.git` | All Applications (GitOps repo) |
| `https://charts.external-secrets.io` | `external-secrets` (ESO chart) |
| `https://prometheus-community.github.io/helm-charts` | `kube-prometheus-stack` |
| `https://helm.elastic.co` | ECK operator |
| `https://fluent.github.io/helm-charts` | Fluent Bit |

If the GitHub repo is **private**, register credentials as a repository Secret
(`bootstrap/argocd/repository-secret.example.yaml` shows the manifest; the token should
come from AWS Secrets Manager via ESO, or be created manually — never committed).
Public chart repos generally work without credentials.

## `argocd repo`

### `argocd repo list`

```bash
argocd repo list
argocd repo list -o url
argocd repo list -o json
argocd repo get https://github.com/deepeshbarod80/enterprise-argocd-gitops.git
```

### `argocd repo add`

```bash
# HTTPS Git repo with token (use Jenkins/GitHub PAT from a protected file or env)
argocd repo add https://github.com/deepeshbarod80/enterprise-argocd-gitops.git \
  --username git --password "$GITHUB_PAT" --upsert

# SSH Git repo
argocd repo add git@github.com:deepeshbarod80/enterprise-argocd-gitops.git \
  --ssh-private-key-path ~/.ssh/id_ed25519 --upsert

# Helm chart repository
argocd repo add https://prometheus-community.github.io/helm-charts \
  --type helm --name prometheus-community --upsert

argocd repo add https://charts.external-secrets.io \
  --type helm --name external-secrets --upsert

# Helm OCI registry (if switching charts to OCI, e.g. ECR Public/private)
argocd repo add 123456789012.dkr.ecr.ap-southeast-2.amazonaws.com \
  --type helm --name ecr-helm --enable-oci --upsert

# GitHub App auth
argocd repo add https://github.com/deepeshbarod80/enterprise-argocd-gitops.git \
  --github-app-id <id> --github-app-installation-id <installation-id> \
  --github-app-private-key-path ./github-app.pem --upsert
```

Flags: `--type git|helm`, `--name` (required for Helm repos), `--username`,
`--password`, `--ssh-private-key-path`, `--tls-client-cert-path`,
`--tls-client-cert-key-path`, `--insecure-skip-server-verification`,
`--insecure-ignore-host-key` (deprecated), `--enable-oci`, `--github-app-*`,
`--project`, `--upsert`.

Prefer ESO-managed Kubernetes Secrets (`argocd.argoproj.io/secret-type=repository`)
over `repo add` for permanent private-repo credentials so they are reproducible in
Git/hub recovery.

### `argocd repo rm`

```bash
argocd repo rm https://github.com/deepeshbarod80/enterprise-argocd-gitops.git
```

Removing a repository used by Applications causes repo fetch errors until it is
re-added (or the Secret is recreated).

## `argocd repocreds`

Repository **credentials templates** matched by URL prefix, used when individual
repos have no explicit credentials. Useful for multiple private repos on one host.

```bash
argocd repocreds list
argocd repocreds add https://github.com/deepeshbarod80/ \
  --username git --password "$GITHUB_PAT" --upsert
argocd repocreds add git@github.com:deepeshbarod80/ \
  --ssh-private-key-path ~/.ssh/id_ed25519 --upsert
argocd repocreds add 123456789012.dkr.ecr.ap-southeast-2.amazonaws.com \
  --type helm --enable-oci
argocd repocreds rm https://github.com/deepeshbarod80/
```

Flags mirror `repo add` (`--username`, `--password`, `--ssh-private-key-path`,
`--tls-client-cert-*`, `--github-app-*`, `--type`, `--enable-oci`, `--upsert`).
Only `--type helm` + `--enable-oci` are valid for Helm OCI credential templates.

## `argocd cert`

Manage repository TLS certificates and SSH known hosts in Argo CD's settings.

```bash
argocd cert list
argocd cert list -o yaml

# Add TLS cert for a self-hosted Git/Helm registry (PEM on stdin or --cert)
argocd cert add-tls git.example.internal < git-ca.crt --upsert

# Add SSH known host entries (from ssh-keyscan)
ssh-keyscan github.com 2>/dev/null | argocd cert add-ssh --batch --upsert

argocd cert rm git.example.internal
argocd cert rm github.com --type ssh
```

Flags: `--upsert`, `--batch` (for `add-ssh`), `--type ssh|https` (for `rm`),
`--cert-data` (depending on version; stdin works as positional/redirected data).
Note: GitHub/GitLab public hosts usually do not need manual certs; add TLS certs only
for internal registries/repos with private CAs.

## `argocd gpg`

Manage GPG public keys used to verify signed Git commits (used together with
`argocd proj add-signature-key` to require/enforce commit signatures per project).

```bash
argocd gpg list
argocd gpg add --from ./maintainer-public.asc
argocd gpg get <KEYID>
argocd gpg rm <KEYID>
```

- Export the signer's public key: `gpg --armor --export <KEYID> > maintainer-public.asc`
- Add the key ID (`gpg --list-keys --keyid-format LONG`) to an AppProject with
  `argocd proj add-signature-key applications <KEYID>` (see
  [`06-projects.md`](06-projects.md)).

## Related repository-secret manifest pattern

If creating the private-repo Secret manually on the hub:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: repo-enterprise-argocd-gitops
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: repository
stringData:
  type: git
  url: https://github.com/deepeshbarod80/enterprise-argocd-gitops.git
  username: git
  password: REPLACE_WITH_GITHUB_PAT_OR_FINE_GRAINED_TOKEN
```

Apply only through ESO/AWS Secrets Manager or kubectl with a protected file; never
commit the real token. See [`docs/secrets-aws-secrets-manager.md`](../secrets-aws-secrets-manager.md).
