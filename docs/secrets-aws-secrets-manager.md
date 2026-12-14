# Secrets management with AWS Secrets Manager

Secrets are **never stored in Git**. Each EKS cluster runs External Secrets Operator
(`external-secrets` chart 2.15.0, namespace `external-secrets`). A cluster-scoped
`ClusterSecretStore` named `aws-secrets-manager` uses the ESO ServiceAccount's IRSA role to
read secrets from the cluster's local AWS region.

## Components

| Location | Purpose |
|---|---|
| `platform/external-secrets/values-common.yaml` | ESO chart defaults, SA name `external-secrets` |
| `platform/external-secrets/values-<cluster>.yaml` | IRSA role ARN per cluster (`eso-<cluster>`) |
| `platform/external-secrets/clusters/<cluster>/cluster-secret-store.yaml` | `ClusterSecretStore aws-secrets-manager` with region |
| `apps/<app>/base/externalsecret.yaml` | Syncs `<app>-secret` from `gitops/<cluster>/<app>` |
| `platform/monitoring/overlays/<cluster>/externalsecret-grafana.yaml` | Grafana admin credentials |
| `platform/argocd/overlays/sys-dev/externalsecret-dex.yaml` | IAM Identity Center SAML cert (`argocd-dex-saml`) |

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

Permission policy (scope to your account/region and secret prefix):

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

## Secret naming and JSON format

Secrets are regional: create each secret in the **same AWS region as the cluster**
(`sys-dev`/`sys-prod`: ap-southeast-2; `pdx-preview`/`pdx-prod`: us-west-2;
`fra-prod`: eu-central-1). The secret value is a JSON key/value object.

| Secrets Manager secret name | Keys (properties) | Consumed by |
|---|---|---|
| `gitops/<cluster>/geocentric` | `api-key`, `database-password` | geocentric Deployment (`geocentric-secret`) |
| `gitops/<cluster>/heliocentric` | `api-key`, `database-password` | heliocentric Deployment (`heliocentric-secret`) |
| `gitops/<cluster>/heliocentric-no-pluto` | `api-key`, `database-password` | heliocentric-no-pluto Deployment (`heliocentric-no-pluto-secret`) |
| `gitops/<cluster>/monitoring/grafana` | `admin-user`, `admin-password` | Grafana (`grafana-admin-credentials`) |
| `gitops/sys-dev/argocd-dex` | `caData` (base64 PEM of IAM Identity Center SAML IdP cert) | Argo CD Dex (`argocd-dex-saml`) |

Example seed commands (replace the values and account/profile as appropriate):

```bash
# Example for sys-dev (ap-southeast-2)
aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/geocentric \
  --secret-string '{"api-key":"replace-me","database-password":"replace-me"}'

aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/heliocentric \
  --secret-string '{"api-key":"replace-me","database-password":"replace-me"}'

aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/heliocentric-no-pluto \
  --secret-string '{"api-key":"replace-me","database-password":"replace-me"}'

aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/monitoring/grafana \
  --secret-string '{"admin-user":"admin","admin-password":"replace-with-strong-password"}'

# Hub-only Dex SAML IdP certificate (base64-encoded PEM)
base64 -w0 idp-cert.pem > idp-cert.b64
aws secretsmanager create-secret --region ap-southeast-2 \
  --name gitops/sys-dev/argocd-dex \
  --secret-string "{\"caData\":\"$(cat idp-cert.b64)\"}"
```

Repeat for each cluster in its region. Use `put-secret-value` to rotate.

## Verification and rotation

```bash
kubectl get clustersecretstore aws-secrets-manager
kubectl -n geocentric get externalsecret geocentric-app-secrets
kubectl -n geocentric get secret geocentric-secret
kubectl -n monitoring get secret grafana-admin-credentials
```

`refreshInterval: 1h` (12h for Dex) re-reads Secrets Manager automatically.
For immediate rotation after updating the AWS secret:
`kubectl -n <ns> annotate externalsecret <name> force-sync=$(date +%s) --overwrite`.

## Troubleshooting

- `SecretSyncedError` with `AccessDenied`: check IRSA role ARN annotation, OIDC trust
  condition (`sub` must be `system:serviceaccount:external-secrets:external-secrets`),
  and the secret prefix in the IAM policy.
- `SecretNotFound`: verify exact secret name including cluster name and region.
- Pod `CreateContainerConfigError`: the app's `ExternalSecret` has not synced yet; check
  ESO logs: `kubectl -n external-secrets logs deploy/external-secrets`.
