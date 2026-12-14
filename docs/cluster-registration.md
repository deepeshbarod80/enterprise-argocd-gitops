# Cluster registration (hub-and-spoke)

Argo CD runs only on `sys-dev`. The four spoke EKS clusters are registered as Argo CD
cluster Secrets in the hub's `argocd` namespace.

## Prerequisites

1. The hub kubeconfig context exists (default name `sys-dev`; override with `HUB_CONTEXT`).
2. AWS credentials that can run `aws eks update-kubeconfig` and `kubectl` against each spoke
   cluster.
3. Real EKS cluster names are filled into `bootstrap/clusters.env`
   (`REPLACE_EKS_CLUSTER_NAME_*`).
4. Network path from the hub (Argo CD application controller) to each spoke's EKS API
   endpoint. The Terraform EKS module keeps endpoints private by default; use VPC peering/
   Transit Gateway/VPN, or restrict public access CIDRs to the hub NAT/egress addresses.

## Register

```bash
HUB_CONTEXT=sys-dev ./bootstrap/register-clusters.sh
```

What the script does per spoke cluster:

1. `aws eks update-kubeconfig` into a temporary kubeconfig.
2. Applies `bootstrap/remote-cluster-rbac.yaml`: ServiceAccount `argocd-manager` in
   `kube-system`, bound to `cluster-admin`, plus token Secret `argocd-manager-token`.
3. Reads the token, cluster CA and API server URL.
4. Creates/updates a Secret in the hub:
   `argocd/cluster-<cluster>` with labels `argocd.argoproj.io/secret-type: cluster`,
   data `name`, `server`, `config` (bearerToken + caData JSON).

## Verify

```bash
kubectl --context sys-dev -n argocd get secrets -l argocd.argoproj.io/secret-type=cluster
argocd cluster list
kubectl --context sys-dev -n argocd get applications
```

Expected destinations: `in-cluster`, `pdx-preview`, `sys-prod`, `fra-prod`, `pdx-prod`.

## Security notes

- The remote `argocd-manager` token is long-lived. Rotate by deleting Secret
  `argocd-manager-token` in the spoke (token controller recreates it), re-running the
  registration step, and updating the hub cluster Secret. Schedule periodic rotation in
  your runbook.
- For stricter production setups, replace `cluster-admin` with a scoped ClusterRole or use
  Argo CD's `execProviderConfig`/EKS access entries with short-lived tokens (requires AWS
  CLI/plugin in the Argo CD repo-server/controller image).
- The cluster Secrets contain bearer tokens: they are not committed to Git and are stored
  only in the hub cluster (encrypt etcd with KMS per your EKS policy).
