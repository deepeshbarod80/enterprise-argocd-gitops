# Argo CD CLI cheat sheet

Quick reference for this repository. Server: `argocd.example.com` (internal ALB/Ingress,
use `--grpc-web`); hub cluster context: `sys-dev`.

```bash
export ARGOCD_SERVER=argocd.example.com
export ARGOCD_OPTS="--grpc-web"
```

## Auth and contexts

```bash
argocd login "$ARGOCD_SERVER" --sso --grpc-web
argocd login "$ARGOCD_SERVER" --auth-token "$ARGOCD_AUTH_TOKEN" --grpc-web
argocd login localhost:8080 --plaintext --insecure      # via kubectl port-forward
argocd relogin
argocd logout "$ARGOCD_SERVER"
argocd context [NAME] | argocd context --delete NAME
argocd account get-user-info
argocd account list
argocd account generate-token --account jenkins --expires-in 8760h
argocd account can-i sync applications 'applications/*'
argocd version --client
```

## Applications

```bash
# Inspect
argocd app list [-o wide|name|json|yaml] [-p platform|applications] [-l SELECTOR]
argocd app get APP [--refresh|--hard-refresh] [--show-operation|--show-params]
argocd app diff APP [--refresh] [--local PATH] [--exit-code]
argocd app manifests APP [--source git|live] [--revision REV]
argocd app resources APP [--tree] [--orphaned]
argocd app logs APP [--tail N] [--follow] [--container C] [--previous]
argocd app history APP

# Sync / wait
argocd app sync APP [--prune] [--dry-run] [--timeout SECONDS] [--resource G:K:[NS/]NAME]
argocd app sync -l 'gitops.enterprise/cluster=sys-prod,gitops.enterprise/component=application' \
  --prune --timeout 600
argocd app wait APP| -l SELECTOR --sync --health --timeout 900
argocd app terminate-op APP

# Mutations (temporary unless mirrored in Git)
argocd app set APP [--kustomize-image ...] [--helm-set ...] [-p key=value]
argocd app unset APP [...]
argocd app patch APP --type merge --patch '{...}'
argocd app patch-resource APP --kind K --resource-name N --namespace NS --patch '{...}'
argocd app delete-resource APP --kind K --resource-name N --namespace NS [--orphan|--force]
argocd app rollback APP HISTORY_ID [--prune]
argocd app edit APP

# Lifecycle
argocd app create -f clusters/<cluster>/apps/<app>.yaml
argocd app delete APP [--cascade=true|false] [--yes]
argocd app actions list APP
argocd app actions run APP ACTION --kind K --resource-name N --namespace NS
```

## Selectors used in this repo

```bash
-l gitops.enterprise/component=app-of-apps
-l gitops.enterprise/cluster=sys-prod
-l gitops.enterprise/component=application
-l gitops.enterprise/component=platform
-l gitops.enterprise/app=geocentric
-l gitops.enterprise/cluster=sys-dev,gitops.enterprise/component=platform
```

## ApplicationSets (Argo CD 2.10+/3.x)

```bash
argocd appset list
argocd appset get cluster-roots -o yaml
argocd appset generate bootstrap/root-appset.yaml
argocd appset create bootstrap/root-appset.yaml
argocd appset delete cluster-roots [--cascade=false]
# Older CLIs: kubectl --context sys-dev -n argocd get|apply|delete applicationset ...
```

## Clusters

```bash
argocd cluster list [-o wide|json|yaml|server]
argocd cluster get sys-prod
argocd cluster add sys-prod --name sys-prod --yes
argocd cluster rotate-auth sys-prod
argocd cluster rm sys-prod
argocd admin cluster generate-spec sys-prod --name sys-prod --output yaml
argocd admin cluster kubeconfig <server-url> /tmp/kubeconfig
argocd admin cluster namespaces | shards | stats
```

## Repositories, certs, GPG

```bash
argocd repo list [-o url|json|yaml]
argocd repo get <repo-url>
argocd repo add <url> [--type git|helm] [--name NAME] [--username U --password P] [--upsert]
argocd repo rm <repo-url>
argocd repocreds list
argocd repocreds add <url-prefix> [--username U --password P] [--upsert]
argocd repocreds rm <url-prefix>
argocd cert list
argocd cert add-tls <host> < cert.crt --upsert
ssh-keyscan github.com | argocd cert add-ssh --batch --upsert
argocd cert rm <host> [--type ssh|https]
argocd gpg list
argocd gpg add --from pubkey.asc
argocd gpg rm <KEYID>
```

## Projects

```bash
argocd proj list
argocd proj get platform|applications [-o yaml|json]
argocd proj create -f project.yaml --upsert
argocd proj delete PROJECT
argocd proj add-source P URL | argocd proj remove-source P URL
argocd proj add-destination P SERVER/NAME NS [--name]
argocd proj remove-destination P SERVER/NAME NS [--name]
argocd proj allow-cluster-resource P GROUP KIND
argocd proj deny-cluster-resource P GROUP KIND
argocd proj allow-namespace-resource P GROUP KIND
argocd proj deny-namespace-resource P GROUP KIND
argocd proj add-orphaned-ignore P GROUP KIND [--name PATTERN]
argocd proj add-signature-key P KEYID
argocd proj role list P
argocd proj role create P ROLE [--description TEXT]
argocd proj role add-policy P ROLE --action ACT --object OBJ --permission allow|deny
argocd proj role add-group P ROLE GROUP
argocd proj role create-token P ROLE [--expires-in 720h] [--token-only]
argocd proj role list-tokens P ROLE
argocd proj role delete-token P ROLE TOKEN-ID
argocd proj windows list P
argocd proj windows add P --kind deny --schedule "0 22 * * 5" --duration 48h \
  --time-zone Australia/Sydney --clusters sys-prod,fra-prod,pdx-prod --namespaces '*'
argocd proj windows delete P WINDOW-ID
```

## Admin (direct kubeconfig access; `--context sys-dev -n argocd`)

```bash
argocd admin export -n argocd --context sys-dev -o backup.yaml
argocd admin import -n argocd --context sys-dev backup.yaml [--dry-run] [--prune]
argocd admin dashboard -n argocd --context sys-dev --port 8080
argocd admin app generate-spec APP --repo URL --path PATH --dest-name NAME --dest-namespace NS
argocd admin app get-reconcile-results -n argocd --context sys-dev --refresh --o yaml
argocd admin proj generate-spec PROJECT ...
argocd admin repo generate-spec REPOURL --type git --username U --password P -o yaml
argocd admin settings validate -n argocd --context sys-dev [--group repositories]
argocd admin settings rbac validate --policy-file policy.csv
argocd admin settings rbac can role:developer sync applications 'applications/*'
argocd admin settings resource-overrides list-actions /tmp/deploy.yaml
```

## Global flags

```text
--server, --auth-token, --grpc-web, --insecure, --plaintext,
--core, --kube-context, --config, --port-forward,
--port-forward-namespace, --loglevel, --logformat, -H/--header
```

See [`README.md`](README.md) for the full guide index.
