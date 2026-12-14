# Secrets management: SOPS in Git + AWS Secrets Manager

This repository uses two complementary mechanisms:

1. **SOPS-encrypted Kubernetes Secrets in GitHub** — all app secrets, Grafana admin
   credentials and the Dex SAML certificate are committed as `secret.enc.yaml` and
   decrypted by KSOPS in the Argo CD repo-server. See `docs/sops-encryption.md`.
2. **AWS Secrets Manager + External Secrets Operator (ESO)** — stores the **SOPS age
   private key** (`gitops/sys-dev/sops-age`, property `keys.txt`) and syncs it to the hub
   as Kubernetes Secret `argocd/argocd-sops-age`. ESO and per-cluster
   `ClusterSecretStore` resources remain installed so runtime/dynamic secrets can also be
   pulled from AWS Secrets Manager without committing them to Git.

Each EKS cluster runs External Secrets Operator (`external-secrets` chart 2.15.0,
namespace `external-secrets`). A cluster-scoped `ClusterSecretStore` named
`aws-secrets-manager` uses the ESO ServiceAccount's IRSA role to read secrets from the
cluster's local AWS region.

## Components

| Location | Purpose |
|---|---|
| `platform/external-secrets/values-common.yaml` | ESO chart defaults, SA name `external-secrets` |
| `platform/external-secrets/values-<cluster>.yaml` | IRSA role ARN per cluster (`eso-<cluster>`) |
| `platform/external-secrets/clusters/<cluster>/cluster-secret-store.yaml` | `ClusterSecretStore aws-secrets-manager` with region |
| `platform/argocd/overlays/sys-dev/externalsecret-sops-age.yaml` | Syncs SOPS age private key into Secret `argocd-sops-age` |
| `apps/*/overlays/<cluster>/secret.enc.yaml` | SOPS-encrypted app Secrets (in Git) |
| `platform/monitoring/overlays/<cluster>/secret.enc.yaml` | SOPS-encrypted Grafana admin credentials |
| `platform/argocd/overlays/sys-dev/secret.enc.yaml` | SOPS-encrypted Dex SAML cert (`argocd-dex-saml`) |

`bootstrap/argocd/install.sh` creates `argocd/argocd-sops-age` from the local age key
file before installing Argo CD (repo-server mounts it at startup). The ExternalSecret
uses `creationPolicy: Merge` so ESO keeps it updated without deleting the bootstrap Secret.

## Required IRSA role (per cluster)

Create IAM role `eso-<cluster>` trusting the cluster's OIDC provider, scoped to the ESO
ServiceAccount, for example:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::REPLACE_AWS_ACCOUNT_ID:oidc-provider/oidc.eks.<region>.amazonaws.com/id/<OIDC_ID>"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "oidc.eks.<region>.amazonaws.com/id/<OIDC_ID>:sub": "system:serviceaccount:external-secrets:external-secrets",
          "oidc.eks.<region>.amazonaws.com/id/<OIDC_ID>:aud": "sts.amazonaws.com"
        }
      }
    }
  ]
}
```

Permission policy (scope to your account/region and secret prefix; hub needs
`gitops/sys-dev/*`, spokes can be restricted or empty until used):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"],
      "Resource": "arn:aws:secretsmanager:<region>:REPLACE_AWS_ACCOUNT_ID:secret:gitops/<cluster>/*"
    },
    {
      "Effect": "Allow",
      "Action": "kms:Decrypt",
      "Resource": "arn:aws:kms:<region>:REPLACE_AWS_ACCOUNT_ID:key/<KMS_KEY_ID>"
    }
  ]
}
```

Omit the KMS statement if Secrets Manager uses the default AWS-managed key.

Set the role ARN in `platform/external-secrets/values-<cluster>.yaml`:

```yaml
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: arn:aws:iam::REPLACE_AWS_ACCOUNT_ID:role/eso-<cluster>
```

## Secret required in AWS Secrets Manager

The SOPS age private key is the only AWS Secrets Manager secret required by this repo's
manifests. It is regional — create it in the **hub region `ap-southeast-2`**:

| Secrets Manager secret name | Property | Consumed by |
|---|---|---|
| `gitops/sys-dev/sops-age` | `keys.txt` (full contents of the age private key file) | ExternalSecret `argocd/argocd-sops-age-sync` → repo-server `SOPS_AGE_KEY_FILE` |

Create it:

```bash
aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/sops-age \
  --secret-string "{\"keys.txt\":\"$(awk '{printf "%s\\n", $0}' ~/.config/sops/age/keys.txt)\"}"
```

Update/rotate it later:

```bash
aws secretsmanager put-secret-value --region ap-southeast-2 \
  --secret-id gitops/sys-dev/sops-age \
  --secret-string "{\"keys.txt\":\"$(awk '{printf "%s\\n", $0}' ~/.config/sops/age/keys.txt)\"}"
```

## Optional: runtime secrets via ExternalSecret

If you later want a secret to come from AWS Secrets Manager at runtime instead of Git,
add an `ExternalSecret` under the relevant overlay (like
`platform/argocd/overlays/sys-dev/externalsecret-sops-age.yaml`):

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: my-runtime-secret
  namespace: my-app
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-secrets-manager
    kind: ClusterSecretStore
  target:
    name: my-runtime-secret
    creationPolicy: Owner
  data:
    - secretKey: password
      remoteRef:
        key: gitops/<cluster>/my-app
        property: password
```

Then create `gitops/<cluster>/my-app` in AWS Secrets Manager in the cluster's region.
Do not commit the plaintext value.

## Verification and rotation

```bash
kubectl get clustersecretstore aws-secrets-manager
kubectl -n argocd get externalsecret argocd-sops-age-sync
kubectl -n argocd get secret argocd-sops-age
kubectl -n argocd get secret argocd-dex-saml
kubectl -n monitoring get secret grafana-admin-credentials
kubectl -n geocentric get secret geocentric-secret
```

`refreshInterval: 1h` re-reads Secrets Manager automatically. For immediate rotation:
`kubectl -n argocd annotate externalsecret argocd-sops-age-sync force-sync=$(date +%s) --overwrite`,
then `kubectl -n argocd rollout restart deploy/argocd-repo-server` so the new age key is mounted.

## Troubleshooting

- `SecretSyncedError` with `AccessDenied`: check IRSA role ARN annotation, OIDC trust
  condition (`sub` must be `system:serviceaccount:external-secrets:external-secrets`),
  and the secret prefix in the IAM policy.
- `SecretNotFound`: verify exact secret name (`gitops/sys-dev/sops-age`) and region
  (`ap-southeast-2`).
- Repo-server cannot decrypt SOPS files: check `kubectl -n argocd get secret argocd-sops-age`
  has `keys.txt` matching the age public key in `.sops.yaml`; see `docs/sops-encryption.md`.
- ESO logs: `kubectl -n external-secrets logs deploy/external-secrets`.
