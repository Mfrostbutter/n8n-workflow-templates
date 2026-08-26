# Changelog

All notable changes to the **n8n Execution Telemetry → Postgres** workflow template.
Format loosely follows [Keep a Changelog](https://keepachangelog.com/). Dates are `YYYY-MM-DD`.

## [2026-08-26]

### Added
- Initial published release. Two-grain collector: execution grain from the paginated list call, node grain one execution at a time through a `batchSize: 1` loop.
- `Config` node holding `api_base_url`, read by all three HTTP Request nodes, so the API address is set in one place.
- `sql/analytics-schema.sql`: three tables, five reporting views, and a write-scoped `n8n_analytics` role.
- Canvas documentation: five zone stickies plus overview, output-reading, and operating-notes panels.
