# Changelog

Each release says which pg_ash it carries. When that is a new one, add a
migration with that version to bring your database up to it.

## 0.1.0 (unreleased)

The first release, carrying pg_ash 2.0.

- `PgAshDashboard.Page`: a LiveDashboard page over pg_ash, with load by wait
  event and query, blocking sessions, comparison with an earlier window, and a
  page per query.
- `PgAshDashboard`: samples, rolls up and rotates without pg_cron, from one
  node at a time, on connections of its own.
- `PgAshDashboard.Migrations`: installs pg_ash from an Ecto migration.
- Tested on Postgres 14 to 19.
