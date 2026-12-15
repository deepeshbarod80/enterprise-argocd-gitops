# Clusters (`argocd cluster` and `argocd admin cluster`)

Covers: `cluster add`, `cluster get`, `cluster list`, `cluster rm`, `cluster rotate-auth`,
and the offline `admin cluster` helpers (`generate-spec`, `kubeconfig`, `namespaces`,
`shards`, `stats`).

## How clusters are registered in this repo

The hub (`sys-dev`) reaches the four spokes through Argo CD **cluster Secrets** in the
`argocd` namespace of the hub. Registration is declarative-ish via
`bootstrap/register-clusters.sh`:

1. `aws eks update-kubeconfig --alias <cluster>`
2. apply `bootstrap/remote-cluster-rbac.yaml` on the spoke (ServiceAccount
   `argocd-manager` + ClusterRoleBinding in `kube-system`)
3. read the ServiceAccount token + CA
4. create hub Secret `cluster-<cluster>` labelled
   `argocd.argoproj.io/secret-type=cluster`
5. Argo CD destination names used in Applications: `in-cluster` (hub) and
   `pdx-preview`, `sys-prod`, `fra-prod`, `pdx-prod` (spokes).

Prefer the script for repeatable/least-privilege spoke onboarding:

```bash
HUB_CONTEXT=sys-dev ./bootstrap/register-clusters.sh
```

`argocd cluster add` performs an equivalent registration flow from a local kubeconfig
context and can be used for ad-hoc clusters; note that it typically installs broader
RBAC in the target cluster unless you pre-provision RBAC.

## `argocd cluster list`

```bash
argocd cluster list                       # default wide output
argocd cluster list -o wide
argocd cluster list -o json | jq '.[] | {server: .server, name: .name, connectionStatus: .connectionState.status}'
argocd cluster list -o yaml
argocd cluster list -o server             # server URLs only
```

Expected servers/names: `https://kubernetes.default.svc` (`in-cluster`) plus the four
spoke EKS API endpoints, each named after the cluster. Status should be `Successful`
(or `Unknown` briefly after hub start); `Failed` indicates network/auth problems.

## `argocd cluster get`

```bash
argocd cluster get in-cluster
argocd cluster get sys-prod               # by cluster name
argocd cluster get https://<eks-api-endpoint>   # or by server URL
argocd cluster get sys-prod -o json
```

Shows connection status, server, project and labels. Check the message when status is
`Failed` (`docs/runbook.md` → "Connection to spoke cluster fails").

## `argocd cluster add`

```bash
# Add the current kubeconfig context as an Argo CD cluster
argocd cluster add sys-prod --name sys-prod --yes

# With an explicit kubeconfig, labels/annotations, and restricted namespaces
argocd cluster add fra-prod \
  --kubeconfig ~/.kube/config \
  --name fra-prod \
  --label gitops.enterprise/cluster=fra-prod \
  --namespace geocentric --namespace heliocentric --namespace heliocentric-no-pluto \
  --project platform \
  --upsert \
  --yes

# EKS using AWS CLI exec auth
argocd cluster add sys-prod \
  --aws-cluster-name <eks-cluster-name> \
  --aws-role-arn arn:aws:iam::<account>:role/<role> \
  --name sys-prod --yes

# Hub's own in-cluster API server (usually already present)
argocd cluster add <kube-context> --in-cluster --name in-cluster --yes
```

Key flags: `--name`, `--kubeconfig`, `--project`, `--namespace` (repeatable managed
namespaces), `--cluster-resources` (manage cluster-scoped resources when namespaces
are restricted), `--label`, `--annotation`, `--shard`, `--in-cluster`, `--aws-cluster-name`,
`--aws-role-arn`, `--exec-command*`, `--upsert`, `-y/--yes`.

## `argocd cluster rotate-auth`

```bash
argocd cluster rotate-auth sys-prod
```

Requests the server to rotate/refresh the cluster auth (for example after the spoke
`argocd-manager` token changes). If the token cannot be regenerated automatically,
re-run `./bootstrap/register-clusters.sh` (creates/updates the cluster Secret), then
check `argocd cluster get sys-prod`.

## `argocd cluster rm`

```bash
argocd cluster rm sys-prod
argocd cluster rm https://<eks-api-endpoint>
```

Removes the cluster Secret from the hub. **Applications targeting that destination
will fail to sync.** Do not remove clusters that still have Applications pointing at
them; remove/retarget Applications in Git first (or during decommissioning).
In this repo the hub skip case is `in-cluster`; removing it breaks `sys-dev` apps.

> `argocd cluster rm` removes only the cluster registration. It does **not** delete
> the spoke cluster or the `argocd-manager` RBAC resources there.

## `argocd admin cluster` (direct Kubernetes access)

These commands work with kubeconfig access to the hub (no API server login needed; can
use `--kube-context sys-dev`).

```bash
# Generate an Argo CD cluster Secret manifest from a local kubeconfig context
argocd admin cluster generate-spec sys-prod \
  --name sys-prod \
  --label gitops.enterprise/cluster=sys-prod \
  --namespace geocentric \
  --output yaml > /tmp/cluster-sys-prod.yaml
# Review before applying (contains bearer token/CA — never commit)
kubectl --context sys-dev -n argocd apply -f /tmp/cluster-sys-prod.yaml
rm -f /tmp/cluster-sys-prod.yaml

# Generate a kubeconfig for a cluster registered in Argo CD
argocd admin cluster kubeconfig https://kubernetes.default.svc /tmp/in-cluster.kubeconfig

# Namespaces Argo CD manages per cluster, controller sharding and stats
argocd admin cluster namespaces
argocd admin cluster shards
argocd admin cluster stats
```

`generate-spec` flags include `--name`, `--kubeconfig`, `--in-cluster`,
`--aws-cluster-name`, `--aws-role-arn`, `--namespace`, `--label`, `--annotation`,
`--project`, `--service-account`, `--bearer-token`, `--generate-bearer-token`,
`--cluster-resources`, `--shard`.

Use `argocd admin cluster kubeconfig` carefully: the generated kubeconfig carries
cluster credentials — write it to a temp path with restricted permissions and delete
after use.

## Verify cluster connectivity

```bash
argocd cluster list -o wide
argocd cluster get sys-prod
kubectl --context sys-dev -n argocd get secrets -l argocd.argoproj.io/secret-type=cluster
kubectl --context sys-dev -n argocd logs deploy/argocd-application-controller --tail=100
```

Troubleshooting guidance for `Failed`/`Unknown` states is in
[`docs/runbook.md`](../runbook.md#connection-to-spoke-cluster-fails) and
[`docs/cluster-registration.md`](../cluster-registration.md).
