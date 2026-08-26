# n8n Execution Telemetry → Postgres

Polls an n8n instance's own public API every 15 minutes and stores every execution, plus every node run inside it, in a Postgres analytics schema. It answers what the built-in Insights summary cannot: which workflow is slow, **which node inside it** is slow, and who is actually using the instance.

n8n prunes execution data (`EXECUTIONS_DATA_MAX_AGE`, two weeks by default). This table becomes the long-term record.

## Flow

```
ScheduleEvery15Min ─┐
RunOnDemand ────────┴→ Config → FetchWorkflowIndex → FlattenWorkflows → UpsertWorkflows
                       (api_base_url)                                          │
       ┌───────────────────────────────────────────────────────────────────────┘
       └→ ReadWatermark → FetchExecutionList → FlattenExecutions → UpsertExecutions
            (rewind mark)  (paginated, no run data)                     │
       ┌────────────────────────────────────────────────┬───────────────┘
       ↓                                                ↓
SelectPendingExecutions → SplitPendingOneAtATime   ReportCollection
   (20, newest first)          ↓         ↑          (v_collector_health)
                        FetchOneExecution │
                               ↓          │
              FlattenOneExecutionNodes → UpsertNodeRuns
```

## Why it's built this way

- **Two phases, not one.** The first version fetched execution pages with `includeData=true` and flattened both grains from the same item stream. It ran the node out of heap. Run payloads on the instance this was built against averaged 49 KB and peaked at 3.6 MB, the container heap ceiling was about 1 GB, and every node hop copies the items. So: execution grain from the cheap list call with no run data, then node grain **one execution at a time** through a `batchSize: 1` loop, capped at 20 per pass. Peak memory is one execution instead of a page of them.
- **A rewind watermark, not a high-water mark.** `ReadWatermark` rewinds to just before the oldest execution still `running`, `waiting`, or `new`, so a run that was in flight when it was first stored gets closed out on a later pass. Anything unfinished for over 24 hours is treated as terminal, otherwise one crashed run anchors the mark forever.
- **It skips its own workflow, and that is correctness.** Its own execution is in flight while it reads the list, so it would store itself as `running`. With `saveDataSuccessExecution: none` n8n then deletes that record on success, leaving an orphan row that is permanently unfinished and permanently anchoring the rewind.
- **One query per batch, not per row.** Each upsert passes the whole batch as a single bound parameter and unnests it in SQL. The `Query Parameters` help text says comma-separated list, which holds for a literal string, but an expression returning a single-element array binds the JSON intact.
- **Every upsert returns exactly one row**, so an empty batch still produces a count. A node handed zero items never runs, and the chain would stop silently on the first quiet pass.
- **Every write is an upsert.** Re-running a pass, or backfilling by hand, costs time and changes nothing.

## Requirements

- n8n, self-hosted or Cloud, with the public API enabled and an API key (**Settings → n8n API**)
- Postgres 12+ for the analytics store
- Two credentials in n8n:

| Credential | Type | Used by |
|---|---|---|
| n8n API | **Header Auth** — name `X-N8N-API-KEY`, value your API key | `FetchWorkflowIndex`, `FetchExecutionList`, `FetchOneExecution` |
| Analytics writer | **Postgres** — connect as the `n8n_analytics` role created by the schema | the five Postgres nodes |

## Setup

1. **Create the schema.** `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f sql/analytics-schema.sql`, then set a real password on the `n8n_analytics` role and grant it `CONNECT` on the database (last line of the file).
2. **Import** `workflow.json`.
3. **Attach credentials** (none are bundled). The three HTTP Request nodes take the Header Auth credential; the five Postgres nodes take the Postgres one.
4. **Set `api_base_url` in the `Config` node.** Default is `http://localhost:5678`. This is the address *the n8n container itself* uses to reach the API, which is not always the address in your browser. In Docker Compose it is usually `http://n8n:5678`; behind a reverse proxy, your public URL.
5. **Run it once by hand** with `RunOnDemand`. `ReportCollection` returns the collector health row: rows at each grain, high water mark, last collected time.
6. **Activate.** The first few passes backfill node grain 20 executions at a time.

### What to tune

| Setting | Where | Default |
|---|---|---|
| `api_base_url` | `Config` | `http://localhost:5678` |
| Poll interval | `ScheduleEvery15Min` | 15 minutes. Must stay well inside your prune window. |
| Executions per page / max pages | `FetchExecutionList` | 100 per page, 25 pages |
| Node grain per pass | `SelectPendingExecutions` `LIMIT` | 20, newest first |
| Which executions get node grain | `SelectPendingExecutions` | all terminal ones. Add `AND status <> 'success'` to collect only the interesting ones. |

## Reading the output

| View | Answers |
|---|---|
| `v_workflow_daily` | runs, failures, failure_pct, in_flight, p50/p95/max latency, average payload size |
| `v_slow_nodes` | per node: runs, avg, p95, total ms, **pct_of_workflow_time** |
| `v_latency_by_version` | latency grouped by `workflowVersionId`: did my edit make it slower |
| `v_usage_by_mode` | runs by trigger mode per day: adoption, not just volume |
| `v_collector_health` | high water mark, last collected time, rows at each grain |

`pct_of_workflow_time` is the one that ends arguments, because it names the node holding the stopwatch. On the instance this was built against it put the model nodes at 90 percent or more of wall clock in every AI workflow, and a whole document extraction chain under 3 percent.

**Latency here is wall clock**, `stoppedAt - startedAt`. A workflow waiting on a human or a Wait node reads as slow and is not. Node grain is what separates thinking from waiting.

## Notes & extensions

- **Do not count in-flight runs as failures.** `v_workflow_daily` excludes `running`, `waiting`, and `new` from the failure percentage. Skip that and every pass looks broken, because the collector's own run is in flight.
- **Gaps in execution ids are normal.** Deleting a workflow takes its executions with it, and a pruned execution records a single `(unavailable)` node row so it stops coming back as pending on every future pass.
- **Node grain lags on purpose.** Newest first, 20 per pass. The recent end stays complete and a long tail lags rather than starving the useful end.
- **Backfill** by raising the pending `LIMIT` and running by hand, watching memory.
- **The role is scoped.** `n8n_analytics` gets SELECT, INSERT, and UPDATE on the `analytics` schema and nothing else: no DELETE, no TRUNCATE, no reach into your operational schemas. Verify those boundaries on your own database rather than assuming them.
- **In production, give it its own database**, not a second schema beside operational data.
- **Multi-instance.** Clone the workflow per instance, or add an `instance` column to the three tables and set it in `Config`, if you want one warehouse across prod, staging, and dev.
- **The workflow saves no data on success**, everything on error. Otherwise every pass stores every payload it just fetched.

## What's in this folder

| File | Purpose |
|---|---|
| [`workflow.json`](workflow.json) | The n8n workflow. Import this. |
| [`sql/analytics-schema.sql`](sql/analytics-schema.sql) | Schema, views, and the write-scoped role. Apply first. |
| [`CHANGELOG.md`](CHANGELOG.md) | Notable changes to this template. |

## License

MIT
