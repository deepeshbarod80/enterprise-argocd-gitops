# Authentication: Dex + AWS IAM Identity Center (AWS SSO)

Argo CD authenticates users through its bundled **Dex** which acts as a SAML 2.0 service
provider client to **AWS IAM Identity Center** (successor to AWS SSO) in the central hub
account. Local admin login is disabled.

## 1. Configure IAM Identity Center

In the IAM Identity Center management account (region where Identity Center is configured):

1. Applications → Add application → **Custom SAML 2.0 application**.
2. Display name: `Argo CD`.
3. Configure:
   - **Application start URL**: `https://argocd.example.com`
   - **Relay state**: leave blank
   - **Session duration**: per policy (e.g. 8h)
   - **Application ACS URL**: `https://argocd.example.com/api/dex/callback`
   - **Application SAML audience** (Sp Entity ID): `https://argocd.example.com/api/dex`
4. Attribute mappings (must match Dex connector config):
   - `email` → `${user:email}` (email format)
   - `groups` → `${user:groups}` (multi-value, if using group-based RBAC)
   - optional `displayName` → `${user:displayName}`
5. Assign the application to the SSO groups/users that need Argo CD access.
6. Download the **IAM Identity Center SAML metadata** / IdP certificate and copy the
   **SAML SSO URL** shown for the application.

> Entity ID (`issuer`) and ACS URL (`redirectURI`) must match exactly. If the URLs differ,
> Dex and IAM Identity Center will reject the assertion or redirect.

## 2. Store the IdP certificate in the SOPS-encrypted Secret

The IAM Identity Center SAML certificate is stored in Git as a SOPS-encrypted Secret at
`platform/argocd/overlays/sys-dev/secret.enc.yaml` (decrypted by KSOPS into Secret
`argocd-dex-saml`, key `caData`). It currently contains a placeholder value; replace it
with the real base64-encoded PEM certificate:

```bash
# base64-encode the PEM certificate (single line, no wrapping)
base64 -w0 idp-cert.pem > idp-cert.b64

# edit the placeholder caData value and paste the base64 certificate, then save
./scripts/sops-edit.sh platform/argocd/overlays/sys-dev/secret.enc.yaml
```

Requires the SOPS age private key (`~/.config/sops/age/keys.txt` or `SOPS_AGE_KEY_FILE`).
See `docs/sops-encryption.md`.

> If your Argo CD version does not expand `$<secret>:<key>` inside `dex.config`, paste the
> base64 certificate directly into `bootstrap/argocd/values.yaml` (`caData`) as a fallback —
> it is a public certificate, not a private key.

## 3. Argo CD Dex configuration

In `bootstrap/argocd/values.yaml`:

```yaml
configs:
  cm:
    url: https://argocd.example.com
    admin.enabled: false
    dex.config: |
      connectors:
        - type: saml
          id: aws-sso
          name: AWS IAM Identity Center
          config:
            ssoURL: https://REPLACE_WITH_IAM_IDENTITY_CENTER_SAML_SSO_URL
            caData: $argocd-dex-saml:caData
            redirectURI: https://argocd.example.com/api/dex/callback
            issuer: https://argocd.example.com/api/dex
            usernameAttr: email
            emailAttr: email
            groupsAttr: groups
            groupsDelim: ","
```

Replace `ssoURL` with the URL from the IAM Identity Center application metadata
(normally `https://portal.sso.<region>.amazonaws.com/saml/assertion/...`) and re-run:

```bash
helm upgrade --install argocd argo/argo-cd --namespace argocd --version 10.20.12 \
  -f bootstrap/argocd/values.yaml --wait
```

## 4. Group-based RBAC

`configs.rbac` in the same values file:

```yaml
configs:
  rbac:
    policy.default: role:readonly
    scopes: "[groups, email]"
    policy.csv: |
      g, argocd-admins, role:admin
      g, platform-sre, role:admin
      g, developers, role:developer
      p, role:developer, applications, get, applications/*, allow
      p, role:developer, applications, sync, applications/*, allow
      p, role:developer, applications, action/*, applications/*, allow
      p, role:developer, logs, get, applications/*, allow
      p, role:developer, projects, get, applications, allow
```

Replace the group names with the exact IAM Identity Center group names (or group IDs if
your attribute mapping emits IDs). Users without a mapped group fall back to `readonly`.
The local `jenkins` account (`accounts.jenkins: apiKey`) is for CI API tokens and does not
use SSO.

## 5. Expose Argo CD with TLS

- Create an internal ALB/Ingress for `argocd.example.com` with an ACM certificate
  (AWS Load Balancer Controller). In `values.yaml` enable `server.ingress` and set
  `hostname`, `annotations` (certificate ARN, internal scheme, HTTPS listener).
- `configs.params.server.insecure: true` is set because TLS terminates at the ALB/Ingress.
- For local testing:

```bash
kubectl -n argocd port-forward svc/argocd-server 8080:80
# open http://localhost:8080 and click "LOGIN VIA AWS IAM IDENTITY CENTER"
# CLI SSO login:
argocd login argocd.example.com --sso --grpc-web --insecure
```

## 6. Verify

```bash
kubectl -n argocd get secret argocd-dex-saml
kubectl -n argocd logs deploy/argocd-dex-server | grep -i saml
kubectl -n argocd get cm argocd-rbac-cm -o yaml
```

Sign in via browser; `argocd account get-user-info --auth-token <token>` or the UI
"User Info" page shows the groups/email claims.

## Troubleshooting

- **"Failed to authenticate" / invalid signature**: certificate mismatch or wrong
  `ssoURL`; ensure `caData` is base64 of the current IdP PEM certificate.
- **Redirect URI mismatch**: ACS URL in IAM Identity Center must be exactly
  `https://argocd.example.com/api/dex/callback`; `configs.cm.url` must match the external URL.
- **Audience/issuer mismatch**: Application SAML audience must equal `issuer`
  (`https://argocd.example.com/api/dex`).
- **User logs in but sees no apps / forbidden**: RBAC group mapping mismatch. Check the
  `groups` claim in the SAML assertion; IAM Identity Center may send group IDs or names.
- **Dex pods crashloop after config change**: check `dex.config` YAML indentation and
  `saml` connector required fields in Dex logs.
- **Break-glass**: if SSO is misconfigured, temporarily set `configs.cm.admin.enabled: true`
  via `kubectl -n argocd edit cm argocd-cm`, get the initial admin password with
  `kubectl -n argocd get secret argocd-secret -o jsonpath='{.data.admin\.password}' | base64 -d`
  (or use `argocd admin initial-password`), fix SSO, then re-disable local admin via Helm.
  Re-enabling local admin creates drift from GitOps-managed values — record any emergency
  change and reconcile back.
