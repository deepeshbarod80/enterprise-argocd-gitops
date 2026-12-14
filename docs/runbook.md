# Operations runbook

## Daily checks

```bash
# Hub Argo CD apps (expect all Synced/Healthy)
argocd app list
# Root apps on hub
kubectl --context sys-dev -n argocd get applications -l gitops.enterprise/component=app-of-apps
# Per-spoke app status via hub labels
kubectl --context sys-dev -n argocd get applications -l gitops.enterprise/cluster=sys-prod
# ESO sync
kubectl --context sys-dev -n external-secrets get pods
kubectl --context sys-dev get clustersecretstore
```

For spoke clusters use the respective kubeconfig context (`aws eks update-kubeconfig
--name <eks> --region <region> --alias <cluster>`).

## Root application OutOfSync / Degraded

1. `argocd app get root-<cluster>` — inspect conditions and last sync result.
2. `argocd app sync root-<cluster>` if Git change did not auto-apply.
3. Check Argo CD application controller logs:
   `kubectl --context sys-dev -n argocd logs deploy/argocd-application-controller`.
4. Check remote cluster reachability from the hub (API endpoint, security groups, token):
   `argocd cluster get <cluster>`.

## Connection to spoke cluster fails

- Verify cluster Secret exists and is labelled `argocd.argoproj.io/secret-type=cluster`.
- Re-run `./bootstrap/register-clusters.sh` to refresh the `argocd-manager` token.
- Verify hub egress can reach the spoke EKS API endpoint (private endpoint requires peering/
  TGW/VPN; public endpoint requires the hub CIDR in `cluster_endpoint_public_access_cidrs`).
- Check the spoke `argocd-manager` ClusterRoleBinding still exists.

## SOPS secret decrypt / ESO age key issues

```bash
# Hub repo-server logs (KSOPS decrypt errors show up here)
kubectl --context sys-dev -n argocd logs deploy/argocd-repo-server --tail=100
# SOPS age key secret and its ESO sync
kubectl --context sys-dev -n argocd get secret argocd-sops-age
kubectl --context sys-dev -n argocd get externalsecret argocd-sops-age-sync
kubectl --context sys-dev -n external-secrets logs deploy/external-secrets --tail=100
# Verify a secret decrypts locally
./scripts/sops-decrypt.sh apps/geocentric/overlays/sys-dev/secret.enc.yaml
```

- `no key could decrypt` / `failed to decrypt`: age private key (`keys.txt` in
  `argocd-sops-age`) does not match the recipient in `.sops.yaml`, or the secret was
  re-encrypted with a different key. Run `sops updatekeys <file>` after key rotation.
- `argocd-sops-age` missing or outdated: bootstrap creates it initially; ESO keeps it in
  sync from AWS Secrets Manager `gitops/sys-dev/sops-age` (region ap-southeast-2).
  Fix the ESO IRSA `AccessDenied`/`SecretNotFound` as below, then
  `kubectl -n argocd rollout restart deploy/argocd-repo-server`.
- `ksops: executable file not found` or `--enable-exec` error: repo-server is not running
  the custom KSOPS image or `kustomize.buildOptions` is missing. Rebuild/push
  `docker/argocd-ksops/Dockerfile` (`scripts/build-argocd-ksops-image.sh`) and check
  `bootstrap/argocd/values.yaml`.
- Plaintext Secret check failure in CI: encrypt with `./scripts/sops-encrypt.sh` and remove
  the plaintext file.

## ESO / AWS Secrets Manager not syncing

```bash
kubectl get clustersecretstore aws-secrets-manager
kubectl describe externalsecret -n argocd argocd-sops-age-sync
kubectl -n external-secrets logs deploy/external-secrets --tail=100
```

- `AccessDenied` → IRSA role ARN / trust policy / secret prefix mismatch.
- `SecretNotFound` → wrong cluster/name/region in AWS Secrets Manager (`gitops/sys-dev/sops-age`
  in `ap-southeast-2`).
- Force refresh:
  `kubectl -n argocd annotate externalsecret argocd-sops-age-sync force-sync=$(date +%s) --overwrite`.

## Argo CD SSO login failing

See `docs/authentication-dex-aws-sso.md` troubleshooting:
- Dex logs: `kubectl -n argocd logs deploy/argocd-dex-server`
- Confirm `argocd-dex-saml` secret has `caData`.
- Confirm IAM Identity Center ACS URL/audience and `ssoURL`.
- Break-glass: temporarily enable `admin.enabled` in `argocd-cm`, use initial admin password,
  then reconcile back to Git-managed values.

## Monitoring / logging issues

- PVC Pending: check EBS CSI driver add-on and `gp3` StorageClass on the cluster.
- Prometheus not scraping an app: check ServiceMonitor namespace, labels
  (`release: kube-prometheus-stack`), and Prometheus target UI.
- Logs missing: check Fluent Bit pods (`kubectl -n logging get pods -l app.kubernetes.io/name=fluent-bit`),
  Logstash logs (`kubectl -n logging logs deploy/logstash`), and Elasticsearch health
  (`kubectl -n logging get elasticsearch logging`). Confirm TCP 5044 path and
  `logging-es-http-certs-public` / `logging-es-elastic-user` secrets exist.
- Elasticsearch disk pressure: increase PVC/storage in overlay values or apply ILM policy.

## Emergency rollback

- Prefer `git revert <commit>` on the affected branch.
- Argo CD UI/CLI rollback is temporary while auto-sync is enabled; follow with a git revert.
- Never manually edit app/platform resources in-cluster for long-term fixes; selfHeal will
  revert them. For emergency in-cluster changes, disable auto-sync deliberately, then
  backport the change to Git.

## Hub disaster recovery

This repository is the source of truth for all Argo CD-managed resources:

1. Provision/recover `sys-dev` and obtain a kubeconfig context.
2. Ensure the SOPS age private key file is available locally (`~/.config/sops/age/keys.txt`)
   and the custom KSOPS repo-server image is present in ECR.
3. Re-run `bootstrap/argocd/install.sh` (recreates the `argocd-sops-age` Secret, Argo CD,
   AppProjects, root ApplicationSet; encrypted secrets are then decrypted by KSOPS).
4. Re-run `bootstrap/register-clusters.sh` to recreate spoke cluster Secrets.
5. Ensure AWS Secrets Manager (`gitops/sys-dev/sops-age`) and IAM roles still exist.
6. Watch root Applications reconcile; workloads on spokes remain running during hub outage.

Cluster Secrets (bearer tokens) are not in Git and must be recreated by the registration
script after a hub loss. Back up/etcd encrypt the hub cluster per EKS best practice.
