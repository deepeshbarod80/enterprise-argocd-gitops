# Observability stack

Every cluster gets its own self-contained observability stack via the app-of-apps:
Prometheus + Grafana (metrics) and Elasticsearch + Logstash + Kibana (logs).

## Metrics: kube-prometheus-stack

Application `<cluster>-monitoring` installs chart `kube-prometheus-stack` 96.2.1
(Prometheus Operator v0.95.2) in namespace `monitoring`.

Included components:

- Prometheus (retention/size/storage per environment, `gp3` PVC)
- Alertmanager
- Grafana (admin credentials from AWS Secrets Manager via ESO)
- node-exporter, kube-state-metrics, kubelet/API server/coredns scrape configs
- Prometheus Operator CRDs (`ServiceMonitor`, `PodMonitor`, `PrometheusRule`, etc.)

Key settings in `platform/monitoring/kube-prometheus-stack/values-common.yaml`:

- `prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues: false` so
  application ServiceMonitors in app namespaces are scraped.
- Grafana dashboard sidecar enabled, label `grafana_dashboard`.

Application metrics: each app's base includes an `apache-exporter` sidecar (port 9117),
a metrics Service (`<deployment>-metrics`) and a `ServiceMonitor` labelled
`release: kube-prometheus-stack` with `interval: 30s`.

Per-environment sizing (`values-<cluster>.yaml`):

| Tier | Replicas apps | Prometheus retention / PVC | Prometheus resources | ES nodes / PVC | ES resources | Kibana | Logstash |
|---|---|---|---|---|---|---|---|
| dev (sys-dev) | 1 | 7d / 20Gi | 250m-1 / 1-2Gi | 1 / 20Gi | 500m / 2Gi | 1 | 1 |
| preview (pdx-preview) | 2 | 7d / 30Gi | 250m-1 / 1-2Gi | 1 / 30Gi | 500m / 2Gi | 1 | 1 |
| prod (3 clusters) | 3 | 15d / 100Gi | 500m-2 / 2-4Gi | 3 / 100Gi each | 1-2 / 4Gi | 2 | 2 |

Access (until internal ALB/Ingress is configured):

```bash
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090:9090
kubectl -n monitoring port-forward svc/kube-prometheus-stack-alertmanager 9093:9093
```

Grafana admin user/password come from the SOPS-encrypted Secret manifest
`platform/monitoring/overlays/<cluster>/secret.enc.yaml` (decrypted by KSOPS into
`grafana-admin-credentials`). The committed value is a placeholder — update it with
`./scripts/sops-edit.sh` (see `docs/sops-encryption.md`). No plaintext password is stored in Git.

## Logs: Elasticsearch, Logstash, Kibana (ECK) + Fluent Bit

Applications per cluster:

| Application | What it installs |
|---|---|
| `<cluster>-eck-operator` | ECK operator chart 3.6.0 in `elastic-system` (CRDs + controller) |
| `<cluster>-logging` | `Elasticsearch` CR `logging` (8.17.0), `Kibana` CR `logging`, Logstash Deployment/ConfigMap/Service in `logging` |
| `<cluster>-fluent-bit` | Fluent Bit DaemonSet chart 0.59.0 in `logging` |

Log flow:

```text
container logs /var/log/containers/*.log
  -> Fluent Bit DaemonSet (tail + kubernetes metadata filter, JSON lines over TCP)
  -> Logstash service logstash.logging.svc:5044 (tcp input, json_lines codec)
  -> Elasticsearch https://logging-es-http.logging.svc:9200
  -> index logs-<namespace>-YYYY.MM.dd
  -> Kibana UI
```

Security details:

- ECK enables TLS and creates `logging-es-http-certs-public`; Logstash mounts its `ca.crt`.
- ECK creates `logging-es-elastic-user` (user `elastic`) used by Logstash.
- No plaintext credentials are stored in manifests or Git.

Access:

```bash
kubectl -n logging port-forward svc/logging-kb-http 5601:5601   # Kibana
# Elasticsearch API (TLS + elastic password from ECK secret):
kubectl -n logging get secret logging-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d
kubectl -n logging port-forward svc/logging-es-http 9200:9200
```

## Sizing and production considerations

- All stateful sets require the `gp3` StorageClass (EBS CSI driver). Without it,
  Prometheus/Elasticsearch PVCs stay `Pending`.
- Production clusters run 3 Elasticsearch nodes; each node is `ReadWriteOnce` with its own
  PVC, so they schedule on different nodes if anti-affinity is configured. Add ECK
  podTemplate affinity/topology spread constraints if required by your HA policy.
- Log retention/index lifecycle (ILM) is not preconfigured. Add an ILM policy and index
  template in Kibana (or an ECK `Elasticsearch` config / init job) for production.
- Alertmanager receivers are left at defaults. Wire Slack/PagerDuty/SNS receivers via
  Alertmanager config in a follow-up values/secret.
- For centralised logging across clusters, point each cluster's Fluent Bit output at a
  central Logstash endpoint; the per-cluster stack is kept to satisfy per-cluster data
  residency and to avoid cross-region dependencies.
