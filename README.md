# PgAshDashboard

A [Phoenix LiveDashboard](https://hexdocs.pm/phoenix_live_dashboard) page for
[pg_ash](https://github.com/NikolayS/pg_ash), Active Session History for
Postgres. It shows what your database was busy with, second by second: which
wait events, which queries, who blocks whom, and how that compares with an hour,
a day or a week ago.

pg_ash itself is plain SQL that samples `pg_stat_activity` into tables. It
usually needs pg_cron to run every second. This library can do that from your
application instead, so nothing has to be installed on the database server.

Neither has anything to do with the Ash framework. "ash" is Active Session
History.

> **Warning: the page shows live query text.** Anyone who can open it sees the statements your database runs and, on the Now
> tab, statements with the values in them. By default they can also pause
> sampling. Put the dashboard's route behind authentication, as you should for
> LiveDashboard anyway.

## Requirements

- Postgres 14 to 19
- Elixir 1.19 or later, Phoenix LiveDashboard 0.8.7 or later
- `pg_stat_statements`, for the text of past queries. It has to be in the
  server's `shared_preload_libraries`, and created in the repo's database with
  `create extension pg_stat_statements`. Without it the page shows query ids
  only.

## Installation

Add it to `mix.exs`:

```elixir
{:pg_ash_dashboard, github: "emadshaaban92/pg_ash_dashboard"}
```

### 1. Install pg_ash in the database

The library carries pg_ash's SQL. Install it with a migration:

```elixir
defmodule MyApp.Repo.Migrations.InstallPgAsh do
  use Ecto.Migration

  # pg_ash's installer owns its transaction and refuses to run inside one.
  @disable_ddl_transaction true

  def up, do: PgAshDashboard.Migrations.up(repo(), version: "2.0")
  def down, do: PgAshDashboard.Migrations.down(repo(), version: "2.0")
end
```

Rolling this migration back removes pg_ash and everything it recorded.

Skip it if pg_ash is there already. If the app's role may not create schemas,
have whoever runs the database install the same release.

### 2. Sample

Add it to the supervision tree of every node, after the repo:

```elixir
children = [
  MyApp.Repo,
  {PgAshDashboard, repo: MyApp.Repo}
]
```

One node at a time does the work, chosen by a lock in the database, and another
takes over when it goes. The nodes don't have to be clustered.

It uses connections of its own, so it keeps sampling when the app's pool is
exhausted: one per node, and a second on the node that samples.

Leave it out of your tests: its connections are outside the SQL sandbox. For
example, with `config :my_app, sample_pg_ash: false` in `config/test.exs`:

```elixir
children =
  [MyApp.Repo] ++
    if Application.get_env(:my_app, :sample_pg_ash, true),
      do: [{PgAshDashboard, repo: MyApp.Repo}],
      else: []
```

Skip this step if pg_cron already drives pg_ash. Don't run both.

### 3. Show the page

```elixir
live_dashboard "/dashboard",
  additional_pages: [
    pg_ash: {PgAshDashboard.Page, repo: MyApp.Repo}
  ]
```

Every option is documented on `PgAshDashboard` and `PgAshDashboard.Page`. The
ones you are most likely to want:

- `:vcpus` on the page: the database server's core count, to draw load against
  capacity. Postgres can't report it.
- `:default_tz` on the page: any timezone but UTC needs a timezone database,
  such as [tz](https://hexdocs.pm/tz).
- `allow_pause?: false` on the page: takes the Pause button away.
- `:connection` on the sampler: see PgBouncer below.

## Good to know

- **PgBouncer.** The sampler holds a session lock, which transaction pooling
  does not keep. If the repo goes through PgBouncer in that mode, pass the
  database's own address: `connection: [hostname: "db.internal", port: 5432]`.
- **Permissions.** Installing pg_ash makes the repo's role its owner. To see what
  other roles run, that role also needs `pg_read_all_stats`
  (`grant pg_monitor to my_app`).
- **The whole server.** pg_ash samples every database on the server. Two apps on
  one server need one sampler between them.
- **Several servers.** Start one `PgAshDashboard` and add one page per repo.
- **Pausing** is kept in the database. It holds for every node, through
  restarts, until someone resumes.
- **Retention.** Raw samples are kept for one to two days by default, and the
  rollups for longer. See `:rotation_period_days`.

## Development

The tests need a Postgres server with `pg_stat_statements` preloaded, preferably
with nothing else running on it, because pg_ash samples the whole server:

```sh
docker run -d -p 5432:5432 -e POSTGRES_USER=admin -e POSTGRES_PASSWORD=admin \
  postgres:18 -c shared_preload_libraries=pg_stat_statements
DATABASE_HOST=localhost mix test
```

`DATABASE_HOST`, `DATABASE_PORT`, `DATABASE_USER` and `DATABASE_PASSWORD` point
them at another server.

## Licence

MIT, see [LICENSE](LICENSE). The SQL in `priv/pg_ash` is an unmodified copy of
pg_ash's own release, by its authors, under the Apache License 2.0, which is
included beside it in `priv/pg_ash/LICENSE`.
