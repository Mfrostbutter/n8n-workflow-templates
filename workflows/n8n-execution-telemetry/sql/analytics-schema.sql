-- n8n Execution Telemetry: analytics store
-- Apply once to the Postgres database that will hold the telemetry. Creates the
-- `analytics` schema, three tables, five reporting views, and a write-scoped role
-- for the workflow to connect as.
--
-- In production, point this at its own database rather than a second schema
-- beside operational data.
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f analytics-schema.sql
--
-- Tables:
--   workflows  : one row per workflow on the instance, so a slow id has a name
--   executions : execution grain, one row per run
--   node_runs  : node grain, one row per node run inside an execution

CREATE SCHEMA IF NOT EXISTS analytics;

CREATE TABLE IF NOT EXISTS analytics.workflows (
  workflow_id text PRIMARY KEY,
  name        text NOT NULL,
  active      boolean NOT NULL,
  first_seen  timestamptz NOT NULL DEFAULT now(),
  last_seen   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS analytics.executions (
  execution_id bigint PRIMARY KEY,
  workflow_id  text NOT NULL,
  status       text NOT NULL,
  mode         text NOT NULL,
  finished     boolean NOT NULL,
  retry_of     text,
  started_at   timestamptz NOT NULL,
  stopped_at   timestamptz,
  duration_ms  bigint GENERATED ALWAYS AS (
                 CASE WHEN stopped_at IS NOT NULL
                      THEN (extract(epoch FROM (stopped_at - started_at)) * 1000)::bigint END) STORED,
  json_size_bytes     bigint,
  workflow_version_id text,
  custom_data         jsonb,
  collected_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS executions_workflow_started_idx ON analytics.executions (workflow_id, started_at DESC);
CREATE INDEX IF NOT EXISTS executions_started_idx          ON analytics.executions (started_at DESC);
CREATE INDEX IF NOT EXISTS executions_status_idx           ON analytics.executions (status);

CREATE TABLE IF NOT EXISTS analytics.node_runs (
  execution_id      bigint NOT NULL REFERENCES analytics.executions(execution_id) ON DELETE CASCADE,
  node_name         text NOT NULL,
  run_index         integer NOT NULL,
  node_type         text,
  execution_status  text,
  execution_time_ms integer,
  started_at        timestamptz,
  previous_node     text,
  items_out         integer,
  error_message     text,
  PRIMARY KEY (execution_id, node_name, run_index)
);
CREATE INDEX IF NOT EXISTS node_runs_name_idx ON analytics.node_runs (node_name);
CREATE INDEX IF NOT EXISTS node_runs_time_idx ON analytics.node_runs (execution_time_ms DESC);

-- Volume and wall-clock latency per workflow per day.
CREATE OR REPLACE VIEW analytics.v_workflow_daily AS
SELECT
  e.workflow_id,
  coalesce(w.name, '(unknown)') AS workflow_name,
  date_trunc('day', e.started_at) AS day,
  count(*)::int AS runs,
  count(*) FILTER (WHERE e.status IN ('error','crashed','canceled'))::int AS failures,
  count(*) FILTER (WHERE e.status IN ('running','waiting','new'))::int AS in_flight,
  -- In-flight runs are neither successes nor failures. Counting them as failures
  -- makes the collector's own running execution look like a fault on every pass.
  round(100.0 * count(*) FILTER (WHERE e.status IN ('error','crashed','canceled'))
        / nullif(count(*) FILTER (WHERE e.status NOT IN ('running','waiting','new')), 0), 1)::float8 AS failure_pct,
  round(avg(e.duration_ms))::bigint AS avg_ms,
  percentile_disc(0.5) WITHIN GROUP (ORDER BY e.duration_ms) AS p50_ms,
  percentile_disc(0.95) WITHIN GROUP (ORDER BY e.duration_ms) AS p95_ms,
  max(e.duration_ms) AS max_ms,
  round(avg(e.json_size_bytes))::bigint AS avg_payload_bytes
FROM analytics.executions e
LEFT JOIN analytics.workflows w USING (workflow_id)
GROUP BY e.workflow_id, w.name, date_trunc('day', e.started_at);

-- Where the time actually goes, per node.
CREATE OR REPLACE VIEW analytics.v_slow_nodes AS
SELECT
  e.workflow_id,
  coalesce(w.name, '(unknown)') AS workflow_name,
  n.node_name,
  n.node_type,
  count(*)::int AS runs,
  count(*) FILTER (WHERE n.execution_status <> 'success')::int AS failures,
  round(avg(n.execution_time_ms))::int AS avg_ms,
  percentile_disc(0.95) WITHIN GROUP (ORDER BY n.execution_time_ms) AS p95_ms,
  max(n.execution_time_ms) AS max_ms,
  sum(n.execution_time_ms)::bigint AS total_ms,
  round(100.0 * sum(n.execution_time_ms)
        / nullif(sum(sum(n.execution_time_ms)) OVER (PARTITION BY e.workflow_id), 0), 1)::float8
    AS pct_of_workflow_time
FROM analytics.node_runs n
JOIN analytics.executions e USING (execution_id)
LEFT JOIN analytics.workflows w ON w.workflow_id = e.workflow_id
GROUP BY e.workflow_id, w.name, n.node_name, n.node_type;

-- Did an edit make it slower? Latency grouped by the workflow version that ran.
CREATE OR REPLACE VIEW analytics.v_latency_by_version AS
SELECT e.workflow_id, coalesce(w.name, '(unknown)') AS workflow_name, e.workflow_version_id,
       count(*)::int AS runs, min(e.started_at) AS first_seen, max(e.started_at) AS last_seen,
       percentile_disc(0.5) WITHIN GROUP (ORDER BY e.duration_ms) AS p50_ms,
       percentile_disc(0.95) WITHIN GROUP (ORDER BY e.duration_ms) AS p95_ms
FROM analytics.executions e
LEFT JOIN analytics.workflows w USING (workflow_id)
WHERE e.workflow_version_id IS NOT NULL
GROUP BY e.workflow_id, w.name, e.workflow_version_id;

-- Usage shape: what is triggering the work.
CREATE OR REPLACE VIEW analytics.v_usage_by_mode AS
SELECT date_trunc('day', started_at) AS day, mode, count(*)::int AS runs
FROM analytics.executions
GROUP BY 1, 2;

-- Collection health. A gap here means telemetry was lost, not that nothing ran.
CREATE OR REPLACE VIEW analytics.v_collector_health AS
SELECT
  count(*)::int                      AS executions_stored,
  max(execution_id)                  AS high_water_mark,
  min(started_at)                    AS oldest_execution,
  max(started_at)                    AS newest_execution,
  max(collected_at)                  AS last_collected_at,
  (SELECT count(*)::int FROM analytics.node_runs) AS node_runs_stored
FROM analytics.executions;

-- Write-scoped role for the workflow's Postgres credential. SELECT, INSERT and
-- UPDATE on this schema and nothing else: no DELETE, no TRUNCATE, no reach into
-- your operational schemas. Set the password from your secret manager.
CREATE ROLE n8n_analytics LOGIN PASSWORD 'CHANGE_ME';
GRANT USAGE ON SCHEMA analytics TO n8n_analytics;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA analytics TO n8n_analytics;
ALTER DEFAULT PRIVILEGES IN SCHEMA analytics GRANT SELECT, INSERT, UPDATE ON TABLES TO n8n_analytics;
REVOKE CREATE ON SCHEMA analytics FROM n8n_analytics;
-- Run separately, substituting your database name:
--   GRANT CONNECT ON DATABASE your_database TO n8n_analytics;
