---
name: noorm
description: >-
    Guide for building applications and tests with the NoORM database SDK (@noormdev/sdk) and composing CLI headless commands for CI/CD pipelines. Use this skill whenever the user imports @noormdev/sdk, calls createContext(), writes Kysely queries in a noorm-managed project, writes database integration tests, sets up CI/CD with noorm commands, manages database schemas or migrations, runs SQL files through noorm, transfers data between databases, manages vault secrets, or discusses noorm in any development context. Also trigger on noorm environment variables (NOORM_*), .sql.tmpl templates, .txt change manifests, a `.noorm/` directory, `db/sql` or `db/changes` folders, change/revert directories, and any task that adds, alters, or drops a table, column, view, function, or seed data in a noorm project. Trigger for any database task in a noorm-managed project: the SDK conventions (named errors, no try-catch, test safety guards) and CLI flags are non-obvious.
---

# NoORM

Database schema and change manager with two interfaces:

- **SDK** (`@noormdev/sdk`) — Programmatic access for application code and tests
- **CLI** (`noorm`) — Headless commands for CI/CD, scripting, and database operations (the TUI is launched separately via `noorm ui`)

## Which Reference to Read

| If the user is... | Read |
|---|---|
| Writing code that imports `@noormdev/sdk` | `references/sdk.md` |
| Writing or bootstrapping database tests | `references/sdk.md` (especially **Testing Patterns**) |
| Calling stored procedures, functions, or TVFs | `references/sdk.md` |
| Using Kysely queries within a noorm context | `references/sdk.md` |
| Setting up CI/CD pipelines with noorm | `references/cli.md` |
| Running noorm commands in the terminal | `references/cli.md` |
| Managing noorm locks (tool-level coordination, not DB engine locks), vault secrets, or data transfers via CLI | `references/cli.md` |
| Configuring `.noorm/settings.yml` or defining stages | `references/config.md` |
| Setting up a new noorm project or understanding config structure | `references/config.md` |
| Adding or changing a table, column, view, function, or seed data | `references/schema-files.md` |
| Deciding whether SQL goes in `sql/` or `changes/`, writing a change, or writing a `.txt` manifest | `references/schema-files.md` |
| Writing `.sql.tmpl` template files | `references/templates.md` (and **Templates** in `references/schema-files.md` for when to use one) |
| Combining SDK code with CLI operations | Read SDK + CLI references |

## Project Layout


`noorm init` creates this:


    db/
    ├── sql/        what the schema IS. `noorm run build` creates a database from nothing with these files
    ├── changes/    how an EXISTING database reaches that state. `noorm change ff` applies them
    ├── AGENTS.md   the user's own steering for this directory. Read it first
    └── CLAUDE.md   imports AGENTS.md


The real locations are `paths.sql` and `paths.changes` in `.noorm/settings.yml`. Projects created before the `db/` layout have `./sql` and `./changes` written in their `paths`; a settings file with no `paths` key means `./db/sql` and `./db/changes`. Read the settings before creating a file, and never add a second `sql/` or `changes/` beside the configured ones.

Four rules that every schema edit follows (details and examples in `references/schema-files.md`):

1. **`sql/` holds the current state and nothing else.** `CREATE` statements and seeds. Each column and constraint is declared once, inline in its `CREATE TABLE`. Write every file so it can run again: `CREATE TABLE IF NOT EXISTS`, `CREATE OR REPLACE`, seeds that skip rows already there. No `ALTER`, `DROP TABLE`, backfill, or history comment.
2. **`changes/` holds every step that moves an existing database to that state.** `ALTER`, `DROP`, backfills, data fixes, written to be safe to run twice (a built database's first `ff` replays every change), each with a `revert/`. A change that has been applied is never edited; add a new one. The one exception is adding a prerequisite file to an older manifest (**When a listed file changes later** in `references/schema-files.md`).
3. **Every edit to `sql/` ships with its change.** Edit `sql/` first, then write the change that brings an already-built database to the same state. Existing databases move with `noorm change ff`, never `noorm run build`.
4. **Reference, do not copy.** A change adds anything net new (table, index, type, view, function, procedure, trigger, seed file) by listing its `sql/` file in a `.txt` manifest (paths relative to `paths.sql`, one per line), and re-creates an edited view, function, procedure, or trigger the same way. An edit to an existing table is an `ALTER` written in the change. Repeated or data-driven SQL (seed rows, grants, per-table triggers, per-environment values, secrets) is a `.sql.tmpl` plus a data file.


## Shared Conventions

These apply to both SDK and CLI usage.

### Dialects

Supported: `postgres`, `mysql`, `mssql`, `sqlite`

SQLite is limited — no stored procedures, no database functions, no TVFs, no impersonation.

### Configuration Resolution

Priority chain (highest wins):

1. Explicit connection overrides (SDK `connection`, or supported creation flags)
2. Environment variables (`NOORM_*`)
3. Stored config (named config from encrypted state)
4. Stage defaults (from `.noorm/settings.yml`)
5. Hard-coded defaults

Env-only mode (no stored config needed): set `NOORM_CONNECTION_DIALECT` + `NOORM_CONNECTION_DATABASE` as environment variables. This is the standard approach for CI/CD pipelines.

An agent session (Claude Code, Codex, MCP) runs on the agent channel, whose default role is `viewer`: it reads but cannot build or write. A test database gives every role admin, so an agent builds and tests against one. With no active config (a clean checkout or CI), the CLI runs env-only with `NOORM_isTest=true`:

    NOORM_CONNECTION_DIALECT=sqlite NOORM_CONNECTION_DATABASE=./test.db NOORM_isTest=true noorm run build

Env-only applies only when no config name resolves, and MCP cannot use it. Otherwise a person checks Test Database on a config (`noorm ci init --test` or the TUI), and the agent selects it with `--config <name>` or `NOORM_CONFIG=<name>`; over MCP, it names that config. The stored flag decides: `NOORM_isTest=true` adds nothing to a stored config and cannot make a non-test one a test config.

Every other config keeps the agent's role, and only a person can create a stored `isTest` config.

Inline SDK resolution, runtime credentials, and the exact environment field spelling are covered in the linked SDK and CLI references. `--config` selects a stored record; `--force` is not a connection override.

### Error Handling

SDK methods throw named errors and let them propagate — this is the primary contract, not an
opt-in. Wrap a call in `attempt()`/`attemptSync()` only when you're going to do something with
the error (translate it, recover, observe, or knowingly ignore it); if you'd just re-throw it
unchanged, skip `attempt` and let it propagate.

Carve-outs that don't follow the throw contract:

- `ctx.noorm.utils.testConnection()` returns `{ ok, error? }` by design — a connection probe
  reporting failure as data, not an exception.
- Transaction callbacks (`ctx.transaction(...)`) must throw to roll back — that's Kysely's own
  transaction contract.
- Raw `ctx.kysely` queries throw like any Kysely call.

Never wrap a `ctx.noorm.*` call in try-catch.

## Common Mistakes

These are the patterns LLMs get wrong most often with noorm:

| Wrong | Right | Why |
|---|---|---|
| Query before `connect()` | Call `ctx.connect()` first | Context starts disconnected |
| Forget `disconnect()` | Always call `ctx.disconnect()` | Leaks connection pool |
| `config: 'production'` in tests | Use `requireTest: true` | Safety guard prevents test code from touching production |
| Stop at `role: viewer` when the task needs a database to build or test against | Point noorm at a database created for the test (env-only `NOORM_isTest=true`, or a person's `isTest` config), never an existing config's database; on a real config, stop and hand the command to the human | A test database gives agents admin; every other config keeps the agent's role |
| Hardcode deployment credentials or environment-specific hosts | Supply them through `NOORM_*` variables or an injected inline `connection` | Keeps application code portable between local and CI environments |
| Mutate `process.env` between concurrent contexts | Pass each context its own inline `connection` | Environment changes are process-global and can race |
| `ctx.proc()` on SQLite | Check `ctx.dialect` first | SQLite has no stored procedures, functions, or TVFs |
| `ctx.tvf()` on MySQL | Check `ctx.dialect` first | MySQL doesn't support TVFs either |
| `Procs = { name: ArgsType }` | `Procs = { name: [ArgsType, ReturnType] }` | Tuple format enables return type inference |
| Assume every `ctx.noorm.*` call returns a tuple | SDK methods throw named errors — wrap with `attempt()` only when you'll do something with the error | Unhandled throws stop the caller immediately; that's the contract |
| Use raw Kysely without noorm | Use `ctx.kysely` from a noorm Context | Misses config resolution, checksums, change tracking |
| `ALTER TABLE`, `DROP TABLE`, or a backfill in a `sql/` file | Put it in `changes/<name>/change/` and write the end state in `sql/` | `sql/` builds an empty database. History belongs to changes |
| A bare `CREATE TABLE` in `sql/` | `CREATE TABLE IF NOT EXISTS` (forms per dialect in `references/schema-files.md`) | A rebuild, or a change that lists the file, fails on a table that already exists |
| Edit a guarded `CREATE TABLE` and expect existing databases to get the edit | Add a change with the `ALTER` | The guard skips a table that exists, so the build reports success and alters nothing |
| Edit `sql/` and stop | Add the change that brings an existing database to the same state | A built database never receives the edit |
| Run `noorm run build` on a database that already has data | `noorm change ff` | Build only re-runs changed files, and a changed `CREATE TABLE` cannot alter an existing table |
| Copy a new table, view, or function into `change/001_*.sql` | List its `sql/` file in a `.txt` manifest | The copy drifts from `sql/`. Manifest paths are relative to `paths.sql` |
| `ALTER` that assumes the table still has its old shape | Guard it: `ADD COLUMN IF NOT EXISTS` | A manifest runs the file's current content, so a database that is behind creates the table with the new column already in it |
| Edit the SQL of a change that was already applied | Add a new change | Databases that already ran it keep the old body and the rest run the new one |
| Hand-write a list of `INSERT`s or `GRANT`s | `.sql.tmpl` with a `roles.yml`-style data file beside it | One data file, one loop, `$.quote()` on every value |
| Put a secret or a per-environment value in plain `.sql` | `.sql.tmpl` with `$.secrets` / `$.config` | Plain files are identical in every environment |
| Create `sql/` at the repo root when `paths.sql` is `./db/sql` | Read `.noorm/settings.yml` first | noorm never reads the stray folder, so its files never run |
| `build.include: [sql/01_tables]` | `build.include: [01_tables]` | Entries are relative to `paths.sql`. A wrong entry matches nothing and still exits 0 |
