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

## ExternalSecret not syncing

```bash
kubectl get externalsecret -A
kubectl describe externalsecret -n geocentric geocentric-app-secrets
kubectl -n external-secrets logs deploy/external-secrets --tail=100
```

- `AccessDenied` → IRSA role ARN / trust policy / secret prefix mismatch.
- `SecretNotFound` → wrong cluster/name/region in AWS Secrets Manager.
- Force refresh: `kubectl -n geocentric annotate externalsecret geocentric-app-secrets
  force-sync=$(date +%s) --overwrite`.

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
2. Re-run `bootstrap/argocd/install.sh` (recreates Argo CD, AppProjects, root ApplicationSet;
   Dex cert is re-synced by ESO once ESO is running).
3. Re-run `bootstrap/register-clusters.sh` to recreate spoke cluster Secrets.
4. Ensure AWS Secrets Manager secrets and IAM roles still exist.
5. Watch root Applications reconcile; workloads on spokes remain running during hub outage.

Cluster Secrets (bearer tokens) are not in Git and must be recreated by the registration
script after a hub loss. Back up/etcd encrypt the hub cluster per EKS best practice.
