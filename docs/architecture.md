# OTel → ClickStack → Iceberg lakehouse on homelab k3s — design

Date: 2026-12-10
Status: draft, awaiting approval

## 1. Intent and why

A learning project assigned by a mentor: architect, build and deploy an observability
data platform (OTel ingestion → ClickHouse hot store → Iceberg v3 lake on S3 with
Unity Catalog → Spark maintenance) on the homelab k3s cluster.

The project serves two purposes at once:

- **Rehearse a production design.** Anything that would carry over to a work cluster is
  built the way production would build it: the OTel data model, the gateway pipeline,
  the ClickHouse schema and TTLs, Iceberg partitioning and table properties, the catalog
  contract, and the Spark jobs.
- **Learn the concepts cheaply.** Plumbing that would be swapped at work takes homelab
  shortcuts: single replicas, a self-hosted S3-compatible store, small sizing, and
  port-forward instead of ingress.

**First deliverable:** a live demo of data flowing end to end, from an app to an
Iceberg table you can query, plus the platform's own alerts and dashboards.

## 2. Goals, non-goals, anti-goals

Goals
- G1. Telemetry (traces, logs, metrics) reaches ClickStack through one otel-gateway,
  from three kinds of senders (the mentor's "3 use cases"), each over **both OTLP/gRPC
  (4317) and OTLP/HTTP (4318)**:
  1. apps using the team's self-developed SDK,
  2. datadog-agent,
  3. an OpenTelemetry Collector.
  The gateway must be able to tell the 3 senders × 2 protocols apart (§6.1).
- G2. An hourly Spark job copies closed time windows from ClickHouse into Iceberg v3
  tables registered in Unity Catalog. The copy is idempotent, so re-running a window is
  safe.
- G3. Spark maintenance jobs run on a schedule: compaction, snapshot expiry,
  orphan-file cleanup, and a demonstrable GDPR-style row delete.
- G4. ClickHouse can query the Iceberg tables in place, as the cold read path.
- G5. NFR: the platform monitors itself. Metrics and logs from the collector,
  ClickHouse and Spark jobs land in the same ClickStack, with dashboards and alerts.
- G6. Everything is declared in this repo and deployed by Argo CD (GitOps).

Non-goals (for the first demo)
- HA or replication for ClickHouse, Postgres, the object store or the catalog.
- Real AWS S3 or S3 Tables.
- Datadog-native protocols into the gateway (the contrib `datadog` receiver). The
  datadog-agent talks to the gateway in OTLP only, like the other two senders.
- Shipping anything to Datadog SaaS.
- Streaming writes into Iceberg, Kafka, and the "landing zone" design B.
- Auth/SSO and TLS between components inside the cluster.

Anti-goals (the project fails if any of these happen, even when the pipeline technically works)
- Plumbing shortcuts leak into the transferable design. For example, ClickHouse
  writing Iceberg itself, or tables created without explicit format v3 and partition
  specs.
- Data silently goes missing between ClickHouse and Iceberg because a ClickHouse TTL
  expires rows before Spark copies them.
- The demo can't be rebuilt from git on a fresh cluster.
- Heavy workloads starve the Pi or existing private workloads.

## 3. Constraints (observed 2026-12-10)

- k3s v1.37.3, two nodes over Tailscale:
  - `acer-homelab`: amd64, 12 CPU, ~31 GiB RAM, ~250 GB disk, control-plane/etcd, nearly idle.
  - `pi`: arm64, 4 CPU, ~7.6 GiB RAM, ~250 GB disk. Already runs existing private workloads.
- Storage: only the `local-path` provisioner (node-local, RWO, no expansion).
- No ingress controller (Traefik disabled). Gateway API CRDs are installed.
- No GitOps controller yet. This repo is empty and not yet a git repository.
- Kubeconfig: `~/.kube/homelab.yaml`.

Placement rule: every stateful or heavy component (ClickHouse, object store, Postgres,
Unity Catalog, Spark driver/executors) pins to `acer-homelab` with a nodeSelector on
`kubernetes.io/hostname`. The Pi gets only the demo load generators and a node-level
agent collector.

## 4. Approaches considered

| | How data reaches Iceberg | Trade-off | Verdict |
|---|---|---|---|
| **A** | Gateway → ClickHouse. An hourly Spark job reads closed windows from ClickHouse and writes Iceberg v3 via Unity Catalog. | One ingest path, and one data model (the ClickStack schema becomes the Iceberg schema). The lake depends on ClickHouse, and TTL must exceed copy lag. | **Chosen** by the user |
| B | Gateway fans out to ClickHouse and to a raw OTLP landing zone on S3. Spark turns the landing files into Iceberg. | Lake independent of ClickHouse, closer to big production setups (often with Kafka). Schema defined twice, more parts. | Later upgrade: add one exporter to the gateway |
| C | ClickHouse `INSERT INTO` Iceberg directly | ClickHouse Iceberg writes are still beta. v3 is partial (no INSERT OVERWRITE, no deletion vectors), so GDPR deletes are impossible. | Rejected |

## 5. Architecture

```
 Use case 1  [pi] demo app on self-developed SDK ──OTLP gRPC + HTTP──┐
 Use case 2  [pi] datadog-agent (OTLP out)       ──OTLP gRPC + HTTP──┤
 Use case 3  [all] otel-agent Collector (DaemonSet: node/k8s         │
             metrics, pod logs) + telemetrygen   ──OTLP gRPC + HTTP──┤
                                                                     ▼
                       otel-gateway (Collector contrib, Deployment)
                       receivers: otlp grpc 4317 / http 4318
                       processors: memory_limiter, k8sattributes, resource, batch
                       exporters: clickhouse
                                       │
                                       ▼
            ClickStack: ClickHouse (single node) + HyperDX UI
            tables otel_logs / otel_traces / otel_metrics_*
            storage policy: hot (local-path) ──move after 2d──▶ s3 disk
            TTL delete after 7d
                 │  hourly Spark copy job (closed hour windows)
                 ▼
   SeaweedFS S3  bucket `lakehouse`  ◀── Iceberg v3 data + metadata
                 ▲                         │ Iceberg REST
   Unity Catalog OSS (Postgres backend) ◀──┘   catalog `otel`, schema `raw`
                 ▲
   Spark Operator: ScheduledSparkApplications
     - copy-to-iceberg (hourly)
     - maintenance (daily): rewrite_data_files, expire_snapshots,
       remove_orphan_files, rewrite_manifests
     - gdpr-delete (on demand, a SparkApplication)
                 │
   ClickHouse DataLakeCatalog (Unity) ── reads Iceberg in place (cold path)
```

### 5.1 Namespaces and components

| Namespace | Component | Deployed via | Node |
|---|---|---|---|
| `argocd` | Argo CD | Helm (bootstrapped once by hand, then self-managed) | acer |
| `observability` | otel-gateway, otel-agent | OpenTelemetry Collector Helm chart (contrib image) | gateway: acer, agent: all |
| `clickstack` | ClickHouse + HyperDX (+ HyperDX's MongoDB) | ClickStack Helm chart | acer |
| `storage` | SeaweedFS (master, volume, filer, S3 gateway) | SeaweedFS Helm chart | acer |
| `catalog` | Unity Catalog OSS server + Postgres | UC Helm chart / manifests, Postgres via a small chart | acer |
| `spark` | Spark Operator + job definitions | Kubeflow Spark Operator Helm chart | acer |
| `demo` | demo app on the self-developed SDK (two Deployments: gRPC, HTTP), telemetrygen | plain manifests | pi |
| `datadog` | datadog-agent with OTLP export (two instances or two exporters: gRPC, HTTP) | Datadog Helm chart / Operator | pi |

### 5.2 Repo layout (Argo CD app-of-apps)

```
gitops/
  bootstrap/            one-time install: bootstrap.sh + Argo CD Helm values
  root/                 top of the app-of-apps tree: root-app (manages itself), AppProjects, self-managed Argo CD, platform + workloads ApplicationSets
  platform/<component>/ app.yaml (chart and/or manifests), values.yaml, manifests/ (Kustomize where needed)
  workloads/<name>/     app.yaml naming a private workload; its manifests live in its own private repo (ADR-0001)
  jobs/spark/           PySpark sources + SparkApplication / ScheduledSparkApplication YAML
  sql/clickhouse/       DDL: storage policy, TTL overrides, DataLakeCatalog database
  docs/                 this spec, runbook, demo script
```

Secrets (S3 keys, Postgres password, UC token) are created out of band with `kubectl create
secret` and documented in the runbook. They never go into git. Sealed Secrets/SOPS
is left for later.

## 6. Transferable design (build these "production style")

### 6.1 OTel gateway pipeline
- Ingress contract: one `otlp` receiver with both `grpc` (0.0.0.0:4317) and `http`
  (0.0.0.0:4318) enabled, behind one ClusterIP Service exposing both ports. All three
  senders use this same contract; there is no sender-specific receiver.
- Sender identification: every sender sets the resource attribute
  `telemetry.source` = `sdk` | `datadog-agent` | `otel-collector`. The gateway's
  `resource` processor fills `telemetry.source=unknown` when missing, so unlabelled
  senders are visible rather than silently merged. The protocol is not stamped on the
  data; it comes from the gateway's own `otelcol_receiver_accepted_*` metrics, whose
  `transport` label is `grpc` or `http`.
- Sender matrix (each must be demonstrably working):

  | Sender | gRPC 4317 | HTTP 4318 |
  |---|---|---|
  | Self-developed SDK app | Deployment `sdk-app-grpc` | Deployment `sdk-app-http` |
  | datadog-agent | OTLP exporter (gRPC) | OTLP/HTTP exporter |
  | otel-agent Collector | `otlp` exporter (DaemonSet default) | `otlphttp` exporter on a second small Collector (or telemetrygen `--otlp-http`) |

- The self-developed SDK is stood in by a thin wrapper around the official OTel SDK.
  It sets `telemetry.source=sdk` and selects the protocol from
  `OTEL_EXPORTER_OTLP_PROTOCOL` (`grpc` / `http/protobuf`). At work, the real SDK
  replaces it; the contract it has to honour is the one above.
- Order: `memory_limiter` → `k8sattributes` → `resource` (add `deployment.environment=homelab`)
  → `batch`. Separate pipelines for traces, logs and metrics, all exporting to `clickhouse`.
- `sending_queue` + `retry_on_failure` turned on for the ClickHouse exporter, so a
  ClickHouse restart doesn't drop data.
- The gateway exposes its own telemetry (`service.telemetry.metrics`), which feeds §6.6.

### 6.2 ClickHouse (ClickStack) model
- Keep the ClickStack/OTel exporter's default schemas (`otel_logs`, `otel_traces`,
  `otel_metrics_{gauge,sum,histogram,...}`). These are the source contract for Iceberg.
- Storage policy `hot_to_s3`: a local volume plus an `s3` disk on SeaweedFS. `TTL ... TO DISK 's3'`
  after 2 days, `DELETE` after 7 days. This is the mentor diagram's "S3 cold tier":
  MergeTree parts on S3. It is separate from the Iceberg copy.
- Retention invariant: ClickHouse delete TTL (7d) ≫ worst-case copy lag (target ≤ 2h,
  alert at 24h).

### 6.3 Iceberg tables (catalog `otel`, schema `raw`)
- Tables: `logs`, `traces`, `metrics_gauge`, `metrics_sum`, `metrics_histogram`
  (the same columns as their ClickHouse sources; map columns stay maps).
- Table properties: `format-version=3`, `write.format.default=parquet`,
  `write.parquet.compression-codec=zstd`, `write.target-file-size-bytes=134217728`,
  `write.distribution-mode=hash`, `write.delete.mode=merge-on-read` (so deletes use v3
  deletion vectors).
- Partition spec: `days(Timestamp)`, `bucket(8, ServiceName)`. Day partitions match the
  time-range queries. Bucketing keeps the partition count bounded when the number of
  services grows, which avoids the small-file problem that `identity(ServiceName)` would cause.
- Sort order: `ServiceName, Timestamp` (traces: `ServiceName, TraceId, Timestamp`) so
  ClickHouse/Spark can skip files by min/max statistics.

### 6.4 Spark jobs (PySpark, Spark Operator)
- **copy-to-iceberg** (hourly, `ScheduledSparkApplication`, `concurrencyPolicy: Forbid`):
  for each table, it takes the closed window `[H-1h, H)`, where H is the start of the
  current hour minus a 10-minute grace period. It reads the window from ClickHouse
  (ClickHouse Spark connector or JDBC) and writes with
  `writeTo(t).overwrite(Timestamp >= start AND Timestamp < end)`. This atomically
  replaces that window, so re-runs and backfills are idempotent. Backfill uses the same
  job with `--start/--end` arguments.
- **maintenance** (daily): `rewrite_data_files` (binpack, then sort), `rewrite_position_delete_files`
  where applicable, `expire_snapshots` (keep 3 days / at least 10 snapshots),
  `remove_orphan_files` (older than 3 days), `rewrite_manifests`.
- **gdpr-delete** (on demand): `DELETE FROM otel.raw.logs WHERE ResourceAttributes['user.id'] = :id`
  against Iceberg. ClickHouse is purged at the same time with a lightweight `DELETE`.
  The demo shows that the deletion-vector files appear and that compaction folds them in.
- Each job emits a success/failure metric and logs via OTLP to the gateway (§6.6).

### 6.5 Catalog
- Unity Catalog OSS, Postgres-backed, exposing its Iceberg REST endpoint. Spark uses
  `org.apache.iceberg.spark.SparkCatalog` with `type=rest` pointing at UC.
- Metastore storage root: `s3://lakehouse/` on SeaweedFS, with path-style access.

### 6.6 NFR: alerts, metrics, dashboards (dogfooded in ClickStack)
- Collect: collector self-metrics, ClickHouse `system.*` metrics (via the collector's
  ClickHouse/Prometheus scrape), Spark job metrics and logs, kubelet/node metrics from
  otel-agent.
- HyperDX dashboards: "Ingest" (spans/logs/metrics per second split by
  `telemetry.source` and by receiver `transport` grpc/http, exporter queue size,
  refused/dropped items), "ClickHouse" (parts, merges, disk usage by volume),
  "Lake" (last successful copy window per table, job duration, files per partition).
- Alerts (HyperDX alerts, delivered to a webhook such as Telegram/Slack, which is the
  builder's choice):
  1. Gateway dropping or refusing data for 5m.
  2. Copy lag > 24h for any table (the data-loss guard for the TTL invariant).
  3. Any Spark job failing twice in a row.
  4. ClickHouse hot disk > 80%.

### 6.7 Cold read path
- In ClickHouse, a `DataLakeCatalog` database points at Unity Catalog, so
  `SELECT ... FROM lake.\`raw.logs\`` works next to the hot `otel_logs`. The demo shows
  the same query answered from hot data and from Iceberg.

## 7. Demo script (definition of done for phase 1)

1. `kubectl get applications -n argocd`: everything Synced/Healthy.
2. All six sender paths running → HyperDX shows live traces/logs/metrics, and the
   "Ingest" dashboard shows data from each of `sdk`, `datadog-agent` and
   `otel-collector`, and on both `grpc` and `http`.
3. Trigger copy-to-iceberg manually → Spark UI/logs succeed → `SELECT count(*)` from
   Iceberg via ClickHouse DataLakeCatalog matches the same window in `otel_logs`.
4. Re-run the same window → the counts are unchanged (idempotency).
5. Run gdpr-delete for a seeded `user.id` → the row is gone in both stores, and the snapshot
   history shows the delete.
6. Run maintenance → the file count per partition drops, and old snapshots expire.
7. Stop ClickHouse briefly → the gateway queue grows and the "dropping data" alert fires;
   start it again → the queue drains.

## 8. Builder-owned decisions (mine to settle, not the user's)

- Exact chart versions. Pin the latest stable at build time and record them in `platform/<component>/app.yaml`.
- ClickHouse Spark connector vs JDBC for reads.
- Which webhook the alerts go to.
- Resource requests and limits. Starting budget on acer: ClickHouse 4 GiB, SeaweedFS 1 GiB,
  Spark driver 1 GiB plus 2 executors at 2 GiB, UC + Postgres 1.5 GiB, collectors 1 GiB total. On the Pi: datadog-agent ~0.5 GiB,
  SDK apps + telemetrygen ~0.5 GiB, which leaves room for existing private workloads.

## 9. Open items / verify before building

- **Unity Catalog OSS Iceberg write support.** Sources say ≥ 0.7.0 supports
  create/write over Iceberg REST, but they disagree on dates and endpoint path. Verify
  against the GitHub releases. Fallback if it doesn't work: Apache Polaris or Lakekeeper
  as the Iceberg REST catalog. This changes the "catalog" box only.
- **Iceberg v3 + deletion vectors in Spark.** Confirm the Iceberg/Spark version pair
  supports v3 writes and DVs (Iceberg ≥ 1.10).
- **ClickHouse DataLakeCatalog with Unity.** Confirm that reading UC-managed Iceberg v3
  tables (including deletion vectors) works in the ClickHouse version ClickStack ships.
  If it doesn't, demo step 3 uses Spark SQL instead.
- **How datadog-agent emits OTLP.** The classic Agent accepts OTLP but ships data out
  in Datadog's own protocol. OTLP *out* is expected to go through the Agent's embedded
  OTel Collector (DDOT) with `otlp` / `otlphttp` exporters. Verify, for the chosen
  Agent version: that DDOT ships those exporters, which signals actually flow out over
  them (agent-collected host metrics and logs, or only what DDOT itself receives), and
  whether the Agent will start without a real Datadog API key. If OTLP-out isn't
  possible, stop and take it back to the mentor before switching to the `datadog`
  receiver, because that breaks the "everything is OTLP" rule.
- arm64: only the Pi workloads (collector, telemetrygen) need arm64 images. Both publish them.
