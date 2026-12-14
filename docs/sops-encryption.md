# SOPS encryption in Git (age + KSOPS)

Kubernetes Secrets that belong in GitHub are encrypted with **SOPS** and committed as
`secret.enc.yaml`. Argo CD decrypts them at render time with **KSOPS** (Kustomize SOPS
plugin) in a custom repo-server image. Only `data`/`stringData` values are encrypted;
`apiVersion`, `kind`, `metadata` and `type` remain readable for code review.

## How it works

```text
GitHub (secret.enc.yaml, SOPS/age encrypted)
  -> Argo CD repo-server (custom image: argocd + kustomize + ksops)
       SOPS_AGE_KEY_FILE=/.config/sops/age/keys.txt
       mounted from Secret argocd-sops-age
  -> decrypted Kubernetes Secret
  -> applied to the target cluster by Argo CD
```

The SOPS age **public** key is committed in `.sops.yaml`. The **private** key is never in
Git:

- Local operator copy: `~/.config/sops/age/keys.txt` (chmod 600)
- Cluster copy: Kubernetes Secret `argocd/argocd-sops-age` (key `keys.txt`), mounted into
  the Argo CD repo-server
- Source of truth: AWS Secrets Manager `gitops/sys-dev/sops-age` (property `keys.txt`,
  region `ap-southeast-2`), synced to the hub by ESO via
  `platform/argocd/overlays/sys-dev/externalsecret-sops-age.yaml`

`bootstrap/argocd/install.sh` creates the initial `argocd-sops-age` Secret from
`$SOPS_AGE_KEY_FILE` (default `~/.config/sops/age/keys.txt`) so repo-server can start
before ESO is installed.

## Files added for SOPS

| Path | Purpose |
|---|---|
| `.sops.yaml` | Creation rules; age recipient + `encrypted_regex: ^(data|stringData)$` |
| `apps/*/overlays/<cluster>/secret.enc.yaml` | Encrypted app Secret `<app>-secret` |
| `apps/*/overlays/<cluster>/secret-generator.yaml` | KSOPS generator pointing at `secret.enc.yaml` |
| `platform/monitoring/overlays/<cluster>/secret.enc.yaml` | Encrypted Grafana admin credentials |
| `platform/argocd/overlays/sys-dev/secret.enc.yaml` | Encrypted Dex SAML IdP certificate (`argocd-dex-saml`) |
| `platform/argocd/overlays/sys-dev/externalsecret-sops-age.yaml` | ESO sync of age key from AWS Secrets Manager |
| `docker/argocd-ksops/Dockerfile` | Custom Argo CD repo-server image with KSOPS + kustomize |
| `scripts/build-argocd-ksops-image.sh` | Build (and optionally push) the custom image |
| `scripts/sops-keygen.sh` | Generate age keypair if you rotate/re-key |
| `scripts/sops-encrypt.sh` | Encrypt a plaintext Secret into `secret.enc.yaml` |
| `scripts/sops-edit.sh` | Edit an encrypted Secret in place via `$EDITOR` |
| `scripts/sops-decrypt.sh` | Print decrypted Secret to stdout (handle carefully) |

The Argo CD values (`bootstrap/argocd/values.yaml`) enable
`kustomize.buildOptions: "--enable-alpha-plugins --enable-exec"`, set the custom
repo-server image, and mount `argocd-sops-age` with `SOPS_AGE_KEY_FILE`.

## Current age public key

`.sops.yaml` currently trusts:

```text
age1zqqa2llsrznvndzuks8t0s3fwxetmkz39df88rq8qmasjshgav8squsyh2
```

The matching private key was generated at `~/.config/sops/age/keys.txt` on this
workstation. **Back it up and store it in AWS Secrets Manager immediately:**

```bash
aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/sops-age \
  --secret-string "{\"keys.txt\":\"$(awk '{printf "%s\\n", $0}' ~/.config/sops/age/keys.txt)\"}"

# Or, if the secret already exists:
aws secretsmanager put-secret-value --region ap-southeast-2 \
  --secret-id gitops/sys-dev/sops-age \
  --secret-string "{\"keys.txt\":\"$(awk '{printf "%s\\n", $0}' ~/.config/sops/age/keys.txt)\"}"
```

To rotate to a new key later: run `./scripts/sops-keygen.sh`, put the new public key in
`.sops.yaml`, run `sops updatekeys <file>` for every `secret.enc.yaml`, update
`argocd-sops-age` in the cluster / AWS Secrets Manager, and restart repo-server:
`kubectl -n argocd rollout restart deploy/argocd-repo-server`.

## Build the custom Argo CD repo-server image

The official Argo CD image does not include KSOPS. Build and push the image, then set the
values in `bootstrap/argocd/values.yaml`:

```yaml
repoServer:
  image:
    repository: <ACCOUNT>.dkr.ecr.ap-southeast-2.amazonaws.com/argocd-ksops
    tag: v3.6.6-ksops-v4.5.1
```

```bash
./scripts/build-argocd-ksops-image.sh \
  123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/argocd-ksops:v3.6.6-ksops-v4.5.1 \
  --push
```

The EKS node role (or configured imagePullSecrets) must be able to pull from ECR.

## Edit or create secrets

Requires `sops` CLI and the age private key (`SOPS_AGE_KEY_FILE` or
`~/.config/sops/age/keys.txt`).

```bash
# Edit an existing encrypted secret (opens $EDITOR; re-encrypts on save)
./scripts/sops-edit.sh apps/geocentric/overlays/sys-dev/secret.enc.yaml

# View decrypted content (do not paste into Git or tickets)
./scripts/sops-decrypt.sh apps/geocentric/overlays/sys-dev/secret.enc.yaml

# Create a new encrypted secret from a plaintext template
cat > /tmp/geocentric-secret.yaml <<'EOF'
apiVersion: v1
kind: Secret
metadata:
  name: geocentric-secret
  namespace: geocentric
type: Opaque
stringData:
  api-key: real-value
  database-password: real-value
EOF
./scripts/sops-encrypt.sh \
  /tmp/geocentric-secret.yaml \
  apps/geocentric/overlays/pdx-preview/secret.enc.yaml
rm -f /tmp/geocentric-secret.yaml
```

The checked-in encrypted files contain **placeholder values** (`REPLACE_WITH_*`) so the
repo stays deployable while you fill in real values. Replace them with `sops-edit.sh`
before production rollout.

KSOPS generator files are plain YAML (no secrets inside):

```yaml
apiVersion: viaduct.ai/v1
kind: ksops
metadata:
  name: geocentric-secret-generator
  annotations:
    config.kubernetes.io/function: |
      exec:
        path: ksops
files:
  - ./secret.enc.yaml
```

Reference it from the overlay `kustomization.yaml`:

```yaml
generators:
  - secret-generator.yaml
```

## Validation

```bash
./ci/scripts/validate.sh
```

The script:

1. Fails if any plaintext Secret containing `data:`/`stringData:` is committed outside
   `*.enc.yaml` (excluding `*.example.yaml`).
2. Verifies every `secret.enc.yaml` has `sops:` metadata and `ENC[AES256_GCM` values.
3. Builds every Kustomize overlay with `kustomize build --enable-alpha-plugins --enable-exec`
   so KSOPS actually decrypts secrets. It needs `kustomize` v5, `ksops` v4.5.1 and the age
   private key on the machine/Jenkins agent.

For Jenkins, store the age private key as a Jenkins *Secret file* credential
`sops-age-key`; `Jenkinsfile` exports it as `SOPS_AGE_KEY_FILE` during validation.

## Secret inventory

| Secret name / namespace | Encrypted file(s) | Keys |
|---|---|---|
| `geocentric-secret` / `geocentric` | `apps/geocentric/overlays/<cluster>/secret.enc.yaml` | `api-key`, `database-password` |
| `heliocentric-secret` / `heliocentric` | `apps/heliocentric/overlays/<cluster>/secret.enc.yaml` | `api-key`, `database-password` |
| `heliocentric-no-pluto-secret` / `heliocentric-no-pluto` | `apps/heliocentric-no-pluto/overlays/<cluster>/secret.enc.yaml` | `api-key`, `database-password` |
| `grafana-admin-credentials` / `monitoring` | `platform/monitoring/overlays/<cluster>/secret.enc.yaml` | `admin-user`, `admin-password` |
| `argocd-dex-saml` / `argocd` | `platform/argocd/overlays/sys-dev/secret.enc.yaml` | `caData` (base64 PEM IdP cert) |

## AWS KMS instead of age (optional)

SOPS also supports AWS KMS. Replace the `age:` line in `.sops.yaml` with:

```yaml
kms: arn:aws:kms:ap-southeast-2:REPLACE_AWS_ACCOUNT_ID:key/REPLACE_KMS_KEY_ID
```

Then:

1. Re-encrypt existing files: `sops updatekeys <file>` for every `secret.enc.yaml`.
2. Annotate the Argo CD repo-server ServiceAccount in `bootstrap/argocd/values.yaml` with
   an IRSA role that has `kms:Decrypt` on that key:
   ```yaml
   repoServer:
     serviceAccount:
       annotations:
         eks.amazonaws.com/role-arn: arn:aws:iam::REPLACE_AWS_ACCOUNT_ID:role/argocd-sops-sys-dev
   ```
3. Remove `SOPS_AGE_KEY_FILE`, the `sops-age` volume/volumeMount, and the
   `argocd-sops-age` bootstrap/ESO secret if you no longer need age.
4. The custom image with KSOPS is still required.

## Security notes

- The age private key is the decryption root for every SOPS secret in this repository.
  Protect it like a production credential; never commit it, email it or paste it into
  tickets. `.gitignore` blocks `keys.txt`/`age.agekey`, but do not rely on it alone.
- The Argo CD hub repo-server is the only component that needs the age private key. Spoke
  clusters receive decrypted Secrets via the hub and do not need the age key.
- SOPS files can be read by anyone with repository read access (ciphertext only); the
  age private key is required to decrypt.
- SOPS authenticates ciphertext with a MAC; modifying encrypted values manually breaks
  decryption. Always use `sops edit` / `scripts/sops-edit.sh`.
