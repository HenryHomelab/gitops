# ClickHouse tiering (`hot_to_s3`)

The policy and the `s3` disk are server config, in [platform/clickstack/values.yaml](../platform/clickstack/values.yaml)
under `settings.extraConfig`. Which tables use the policy, and when their parts move, is table DDL.
The otel-gateway exporter creates the tables (`CREATE TABLE IF NOT EXISTS`, `ttl: 168h`) and
never alters them, so the DDL below is applied once by hand and survives restarts.

| Piece | Where | Value |
|---|---|---|
| Disk `s3` | values.yaml | SeaweedFS `clickhouse-cold/data/`, identity `clickhouse` |
| Keys | Secret `clickstack/clickhouse-s3` | derived by External Secrets from `storage/seaweedfs-s3-config` ([manifests](../platform/clickstack/manifests/clickhouse-s3.yaml)) |
| Policy `hot_to_s3` | values.yaml | volume `hot` = disk `default` (NVMe PVC), then `cold` = disk `s3` |
| Move / delete | table TTL | to `s3` after 2 days, deleted after 7 |

The S3 objects have random names, and the map from parts to objects lives on the PVC
(`/var/lib/clickhouse/disks/s3/`). Losing the PVC orphans the cold data. This is a storage tier,
not a backup; the Iceberg copy (architecture §6.3) is the durable export.

## Opt the tables in

Run as `default` (`kubectl -n clickstack exec -it clickstack-clickhouse-clickhouse-0-0-0 -- clickhouse-client`).
`MODIFY TTL` replaces the whole TTL clause, so the 7-day delete is repeated.

```sql
-- logs and traces: Timestamp
ALTER TABLE otel_logs   MODIFY SETTING storage_policy = 'hot_to_s3';
ALTER TABLE otel_logs   MODIFY TTL toDateTime(Timestamp) + INTERVAL 2 DAY TO DISK 's3',
                                   toDateTime(Timestamp) + INTERVAL 7 DAY DELETE;
ALTER TABLE otel_traces MODIFY SETTING storage_policy = 'hot_to_s3';
ALTER TABLE otel_traces MODIFY TTL toDateTime(Timestamp) + INTERVAL 2 DAY TO DISK 's3',
                                   toDateTime(Timestamp) + INTERVAL 7 DAY DELETE;

-- metrics: TimeUnix (repeat for _sum, _histogram, _exponential_histogram, _summary)
ALTER TABLE otel_metrics_gauge MODIFY SETTING storage_policy = 'hot_to_s3';
ALTER TABLE otel_metrics_gauge MODIFY TTL toDateTime(TimeUnix) + INTERVAL 2 DAY TO DISK 's3',
                                          toDateTime(TimeUnix) + INTERVAL 7 DAY DELETE;
```

`otel_traces_trace_id_ts` is left on the hot disk. It is small and partitioned by week, so its
parts would only become movable close to the 7-day delete.

If the tables are ever recreated (a dropped table, a new cluster), run this again.

## Check it

```sql
SELECT policy_name, volume_name, volume_priority, disks FROM system.storage_policies;  -- hot is priority 1
SELECT table, disk_name, count() parts, formatReadableSize(sum(bytes_on_disk)) size
FROM system.parts WHERE active AND database = 'default' GROUP BY table, disk_name ORDER BY table;
SELECT event_time, table, part_name, disk_name, error
FROM system.part_log WHERE event_type = 'MovePart' ORDER BY event_time DESC LIMIT 20;
```

`skip_access_check` is on, so bad keys don't stop the server. They show up on the first move
instead. To test the disk straight away:

```sql
ALTER TABLE otel_logs MOVE PARTITION tuple(toDate(now() - INTERVAL 3 DAY)) TO DISK 's3';
```

## Gotchas

- The operator writes `extraConfig` as JSON with sorted keys, so volume order comes from
  `volume_priority`, not from the order in values.yaml.
- `move_factor` is measured against the whole NVMe filesystem (local-path doesn't enforce the
  50Gi request), so in practice only the TTL moves parts.
- Queries reaching past 2 days read from SeaweedFS on the HDD and are slower. A `cache` disk in
  front of `s3` is the fix if HyperDX gets sluggish on those ranges.
- After the `clickhouse` key is rotated in `seaweedfs-s3-config`, External Secrets updates
  `clickhouse-s3` within an hour, but ClickHouse reads env only at start: restart the pod.
