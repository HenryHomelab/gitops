# SeaweedFS

S3-compatible object store for the platform: the ClickHouse S3 cold tier (bucket `clickhouse-cold`)
and the Iceberg lake (bucket `lakehouse`). One `weed server` pod runs the master, volume server,
filer and S3 gateway (`allInOne`), pinned to acer-homelab, with data on the HDD
(`local-path-hdd` PVC → `/hdd/k8s/storage/seaweedfs-all-in-one-data/`).

| Endpoint (in cluster) | Port |
|---|---|
| S3 API | `http://seaweedfs-all-in-one.storage.svc.cluster.local:8333` (path-style) |
| Filer UI/API | `:8888` |
| Master UI | `:9333` |

## Credentials Secret (out of band)

The pod mounts `seaweedfs-s3-config` (key `seaweedfs_s3_config`) and won't start without it.
One identity per consumer, each limited to its own bucket, plus `admin`:

```bash
export KUBECONFIG=~/.kube/homelab.yaml
key() { openssl rand -hex "$1"; }
kubectl create namespace storage --dry-run=client -o yaml | kubectl apply -f -
cat > /tmp/s3.json <<EOF
{"identities": [
  {"name": "admin", "credentials": [{"accessKey": "$(key 10)", "secretKey": "$(key 20)"}],
   "actions": ["Admin", "Read", "List", "Tagging", "Write"]},
  {"name": "clickhouse", "credentials": [{"accessKey": "$(key 10)", "secretKey": "$(key 20)"}],
   "actions": ["Read:clickhouse-cold", "List:clickhouse-cold", "Tagging:clickhouse-cold", "Write:clickhouse-cold"]},
  {"name": "lakehouse", "credentials": [{"accessKey": "$(key 10)", "secretKey": "$(key 20)"}],
   "actions": ["Read:lakehouse", "List:lakehouse", "Tagging:lakehouse", "Write:lakehouse"]}
]}
EOF
kubectl -n storage create secret generic seaweedfs-s3-config --from-file=seaweedfs_s3_config=/tmp/s3.json
rm /tmp/s3.json
```

Read a consumer's keys back with:

```bash
kubectl -n storage get secret seaweedfs-s3-config -o jsonpath='{.data.seaweedfs_s3_config}' | base64 -d | jq '.identities[] | select(.name=="lakehouse").credentials[0]'
```

After changing the Secret, restart the pod (`kubectl -n storage rollout restart deploy/seaweedfs-all-in-one`):
under Argo CD the chart can't checksum a Secret it doesn't own. Consumers that read keys at
start (ClickHouse) need a restart too once their derived Secret refreshes.

## Consumers

Consumers never get a hand-made copy of their keys. Each one gets a Secret in its own namespace
that External Secrets ([platform/external-secrets](../external-secrets/values.yaml)) derives from
this one, holding only its own identity. Each consumer's ServiceAccount needs read access to
`seaweedfs-s3-config`, granted in [manifests/s3-config-readers.yaml](manifests/s3-config-readers.yaml).

| Identity | Derived Secret | Defined in |
|---|---|---|
| `clickhouse` | `clickstack/clickhouse-s3` | [platform/clickstack/manifests](../clickstack/manifests/clickhouse-s3.yaml) |
| `lakehouse` | not yet (Spark, catalog) | |

The reader ServiceAccount can read the whole JSON, `admin` included, and so can anyone allowed
to create an ExternalSecret against that store. The derived Secret holds only the one identity.

## Smoke test

```bash
kubectl -n storage port-forward svc/seaweedfs-all-in-one 8333:8333 &
AWS_ACCESS_KEY_ID=<admin key> AWS_SECRET_ACCESS_KEY=<admin secret> \
  aws --endpoint-url http://localhost:8333 --region us-east-1 s3 ls
```

## Known noise

The chart always renders `seaweedfs-sftp-secret` in allInOne mode (a pre-install hook with random
passwords). SFTP is off, so nothing reads it; it is rewritten on each sync.
