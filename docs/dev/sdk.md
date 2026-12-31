# noorm SDK


## Overview

The noorm SDK provides programmatic access to noorm-managed databases. Use it for:

- **Test suites** - Reset and seed databases between tests
- **Scripts** - Data transforms, exports, and automation
- **CI/CD** - Headless database operations
- **SDK generation** - Introspect schema to generate types


## Installation

The SDK is published as a standalone `@noormdev/sdk` package and needs Node 22.13 or newer, `kysely`, and the driver for your dialect:

```bash
pnpm add @noormdev/sdk kysely pg
```

| Dialect | Driver |
|---|---|
| PostgreSQL | `pg` |
| MySQL | `mysql2` |
| SQLite | `better-sqlite3` |
| SQL Server | `tedious` |

Drivers are optional peer dependencies, so install only the one you use. Tarn is bundled and does not need a separate install.


## Quick Start

```typescript
import { createContext } from '@noormdev/sdk'

// Create a typed context for the 'dev' config
const ctx = await createContext<{ users: { id: number; name: string } }>({
    config: 'dev',
})

// Connect to the database
await ctx.connect()

// Type-safe queries via Kysely (top-level)
const users = await ctx.kysely
    .selectFrom('users')
    .select(['id', 'name'])
    .execute()

// Noorm operations via namespace
await ctx.noorm.changes.ff()

// Disconnect when done
await ctx.disconnect()
```


## API Structure

The Context API is split into two levels:

**Top-level** — SQL-focused operations you use in application code:
- `kysely`, `dialect`, `connected` — properties
- `connect()`, `disconnect()` — lifecycle
- `transaction()`, `proc()`, `func()`, `tvf()` — SQL execution
- `impersonate()` — run queries as another database principal (callback or explicit scope)
- `withSchema()` — derive a context scoped to one schema (same connection, fresh types)
- `noorm` — namespace for management operations

**ctx.noorm** — noorm management operations, organized by namespace:
- `run`: `build()`, `file()`, `files()`, `dir()`, `discover()`, `preview()`
- `pipelines`: `run()`, `history()`, `getRun()`
- `db`: `truncate()`, `teardown()`, `previewTeardown()`, `reset()`, `overview()`, `listTables()`, `describeTable()`, `listViews()`, `describeView()`, `listProcedures()`, `describeProcedure()`, `listFunctions()`, `describeFunction()`, `listTypes()`, `describeType()`, `listIndexes()`, `listForeignKeys()`
- `changes`: `apply()`, `revert()`, `ff()`, `next()`, `rewind()`, `status()`, `pending()`, `history()`, `historyForChange()`, `getFileHistory()`, `create()`, `addFile()`, `removeFile()`, `renameFile()`, `reorderFiles()`, `delete()`, `discover()`, `parse()`, `validate()`
- `lock`: `acquire()`, `release()`, `status()`, `withLock()`, `forceRelease()`
- `dt`: `exportTable()`, `importFile()`
- `transfer`: `to()`, `plan()`
- `templates`: `render()`
- `secrets`: `get()`, `list()`, `set()`, `delete()`
- `vault`: `init()`, `status()`, `set()`, `get()`, `getAll()`, `list()`, `delete()`, `exists()`, `propagate()`, `copy()`
- `utils`: `checksum()`, `testConnection()`
- Properties: `config`, `settings`, `identity`

For a connected pipeline invocation and history lookup, see [SQL pipelines](/guide/sql-pipelines#sdk) and the [SDK reference](/reference/sdk#ctx-noorm-pipelines).

The event bus is **not** on the context. It is a process-global singleton exported
as `noormObserver` from the package root — one `ObserverEngine` shared by every
context in the process. See [Event Subscriptions](#event-subscriptions).


## API Reference


### Factory Function

#### `createContext(options)`

Creates an SDK context for programmatic database access.

```typescript
import type { CreateContextOptions as SdkOptions } from '@noormdev/sdk'

interface CreateContextOptions {
    config?: string | false  // Config name (or use NOORM_CONFIG env var); false uses no stored config
    name?: string            // Name for a context that uses no stored config
    connection?: SdkOptions['connection'] // Inline fields, pool and driver options, runtime hooks
    projectRoot?: string     // Project root path (see note below)
    requireTest?: boolean    // Refuse if config.isTest !== true
    channel?: Channel        // 'user' (default) or 'agent' — which access role applies
    yes?: boolean            // Pre-confirm 'confirm'-tier permissions (default: false)
    stage?: string           // Stage name for stage defaults
}
```

> **Finding the project root**: `projectRoot` defaults to `process.cwd()`. That's correct when your script runs from the project directory. When running from elsewhere (a monorepo tooling package, a CI step with a different working directory), pass the directory containing `.noorm/` explicitly:
> ```typescript
> const ctx = await createContext({ projectRoot: '/path/to/project' })
> ```

```typescript

const ctx = await createContext<MyDatabase>({
    config: 'test',
    requireTest: true,
})
```

The public `connection` type is indexed from the exported `CreateContextOptions`, and is also exported as `InlineConnection`. Callbacks and `driver` stay outside persisted `Config`.

**Which config a context uses:**

A stored config is selected by the `config` option, then `NOORM_CONFIG`, then the active config. The active config counts only when `connection` is absent. With `NOORM_CONFIG=<stored>` and an inline `connection`, the stored config is the base and the inline fields go on top.

`config: false` uses no stored config. It ignores `NOORM_CONFIG` and the active config, so a service that inherits `NOORM_CONFIG` from its environment can still open an unrelated database:

```typescript
const reports = await createContext({
    config: false,
    name: 'reports',
    connection: { dialect: 'postgres', host: 'reports.internal', database: 'reports', user: 'app' },
})
```

`name` names a context that uses no stored config. Without it, two inline contexts in one process are both named `__inline__`, and their events cannot be told apart. The name is reported as `ctx.noorm.config.name` and as `configName` on events and errors. It wins over `NOORM_NAME`. Whichever source names the context, `createContext()` throws when a stored config has that name.

The name is also a key. Change history, run checksums, locks, pipeline history and local secrets are stored under it, so a database reopened under another name shows its applied changes as pending and runs its build again. Pick one name per database and keep it. `createContext()` throws when `name` is passed while a stored config is selected, and when a stored config already has that name, because the context would read and write that config's secrets.

A name restricts and never selects defaults. A stage with the same name still applies its protected ceiling and its `isTest: false`, and so does the stage of the name it displaced (`NOORM_NAME`, `__inline__`, or `__env__`). A stored config under the displaced name still decides whether `isTest` is trusted. A stage's defaults (`isTest: true`, `access`, connection fields) apply only through the `stage` option or `NOORM_NAME`, exactly as they do without `name`.

**Pool, keepalive, and driver options:**

| Option | What it does |
|---|---|
| `connection.pool` | Typed per dialect on the inline `connection`. PostgreSQL takes `min`, `max`, `idleTimeoutMs`, `maxLifetimeMs`, `maxUses`, `allowExitOnIdle`. MySQL and MSSQL take `min`, `max`, `idleTimeoutMs`, `acquireTimeoutMs`, `createTimeoutMs`, `reapIntervalMs` |
| `connection.keepAliveInitialDelayMs` | PostgreSQL and MySQL. Milliseconds of idle before the first TCP keepalive probe |
| `connection.driver` | Inline only. An object merged into the driver's own options: the `pg` Pool config, the mysql2 connection options, or the tedious `options` block |

Pool options and `keepAliveInitialDelayMs` are also valid in a stored config and as `NOORM_CONNECTION_*` variables. An option the dialect cannot honor fails validation in all three places, and so does a pool key noorm does not know, so a pool setting is never ignored without an error. MySQL pools through Tarn for a string password and a password callback alike.

**Certificates:** `connection.ssl` takes `ca`, `cert` and `key` as PEM text, or `caFile`, `certFile` and `keyFile` as paths, plus `rejectUnauthorized`. One field takes one form. noorm reads the files each time a pool opens, on every connect attempt, so a rotated certificate needs no new context. A relative path resolves from `projectRoot`, which defaults to the working directory, and a leading `~/` from the home directory. A file that is not a readable regular file, or is empty, over 1 MiB, or holds no PEM block, rejects `connect()` with `SslFileError` (`field`, `path`, `code`), exported from `@noormdev/sdk`. The error carries no file content, and `connect()` does not retry it. See [TLS certificates](/reference/sdk#tls-certificates).

```typescript
const ctx = await createContext({
    config: false,
    name: 'orders',
    projectRoot: '/srv/app',
    connection: {
        dialect: 'postgres',
        host: 'db.internal.corp',
        database: 'orders',
        user: 'app',
        ssl: { caFile: 'certs/corp-ca.pem' },
    },
})
```

`driver` cannot select the target, the credentials, or TLS. Keys such as `host`, `database`, `user`, `password`, and `ssl` are rejected by `createContext()`, because a trusted `isTest` config's access is bound to the connection target noorm resolved. SQLite accepts no driver options.

The [SDK connection reference](/reference/sdk#createcontext-options) has the per-dialect tables: [pool options](/reference/sdk#pool-options), [driver options](/reference/sdk#driver-options), [runtime credentials](/reference/sdk#runtime-credentials), TLS identity hooks, session controls, and [pool failure events](/reference/sdk#pool-connection-failures).

**Safety Options:**

- `requireTest: true` - Throws `RequireTestError` if the config doesn't have `isTest: true`. Use this in test suites to prevent accidentally running against production.

- `channel: 'agent'` - Enforces the config's `access.agent` role instead of `access.user` for destructive operations (`truncate`, `teardown`, `reset`, `changes.revert`) and for reads gated by `explore` (the `db` explore methods and change history). Use this when embedding the SDK behind an MCP-like surface. Defaults to `'user'`. A denied or unconfirmable operation throws `ProtectedConfigError`. See [Access Roles](./config.md#access-roles).

- `yes: true` - Pre-confirms `confirm`-tier permissions, the programmatic equivalent of the CLI's `--yes`. The SDK has no prompt, so without it a `confirm` cell blocks like an outright denial. Setting `NOORM_YES` in the environment has the same effect (`checkPolicy` consults it before returning `requiresConfirmation`). Both are **user-channel only**: on `agent`, `confirm` collapses to deny before either is read, so an agent cannot walk through a gate meant for a human.


### Environment Variable Support

The SDK supports environment variable overrides and env-only mode for CI/CD.


#### ENV Overrides

Override any config property via `NOORM_*` environment variables:

```bash
# Override connection host for CI runner
export NOORM_CONNECTION_HOST=db.ci.internal
export NOORM_CONFIG=staging
```

```typescript
// SDK uses 'staging' config with host overridden
const ctx = await createContext()
```

Connection fields follow the [shared resolution order](/dev/config#config-resolution), with inline SDK `connection` values above environment overrides.


#### Env-Only Mode (No Stored Config)

In CI pipelines, you can run without any stored configs:

```bash
# GitHub Actions
env:
    NOORM_CONNECTION_DIALECT: postgres
    NOORM_CONNECTION_HOST: ${{ secrets.DB_HOST }}
    NOORM_CONNECTION_DATABASE: ${{ secrets.DB_NAME }}
    NOORM_CONNECTION_USER: ${{ secrets.DB_USER }}
    NOORM_CONNECTION_PASSWORD: ${{ secrets.DB_PASSWORD }}

steps:
    - run: node deploy.js
```

```typescript
// deploy.js - no config name needed
const ctx = await createContext()
await ctx.connect()
await ctx.noorm.changes.ff()
await ctx.disconnect()
```

Minimum required env vars for env-only mode:
- `NOORM_CONNECTION_DIALECT` (postgres, mysql, sqlite, mssql)
- `NOORM_CONNECTION_DATABASE`

See the [Configuration documentation](./config.md) for the full list of supported environment variables.


### Top-Level Properties

| Property    | Type         | Description                                  |
|-------------|--------------|----------------------------------------------|
| `kysely`    | `Kysely<DB>` | Direct Kysely access (requires connect())    |
| `dialect`   | `Dialect`    | Database dialect (postgres, mysql, etc.)      |
| `connected` | `boolean`    | Whether currently connected                   |
| `noorm`     | `NoormOps`   | Noorm management operations (lazy singleton)  |


### Lifecycle Methods

#### `connect()`

Establishes the database connection.

```typescript
await ctx.connect()

// One attempt, no wait
await ctx.connect({ retries: 1, delay: 0 })
```

The argument is `ConnectionRetryOptions` (`retries`, `delay`, `backoff`), exported as a type. A failed connect throws `DatabaseConnectionError` when noorm can explain the driver's or server's error. It carries the original error as `cause`, plus `serverCode` and `serverMessage`.

A connection with a password callback behaves differently in two ways. noorm does not retry it, because a retry would ask the callback for another credential. An error the callback itself throws comes back as the same object, so the provider's error class still matches `instanceof`.

#### `disconnect()`

Closes the database connection.

```typescript
await ctx.disconnect()
```


### Transactions

#### `transaction<T>(fn)`

Execute operations within a database transaction. The callback receives a full Kysely `Transaction<DB>` with query builder, `sql` template literal, and all Kysely features.

```typescript
import { sql } from 'kysely'

const result = await ctx.transaction(async (trx) => {
    await trx
        .updateTable('accounts')
        .set({ balance: sql`balance - ${100}` })
        .where('id', '=', 1)
        .execute()
    await trx
        .updateTable('accounts')
        .set({ balance: sql`balance + ${100}` })
        .where('id', '=', 2)
        .execute()
    return { transferred: 100 }
})
```

The handle also carries `proc`, `func`, and `tvf`, typed off the context's `Procs`, `Funcs`, and `Tvfs` and running on the transaction's connection. Use them when a routine call needs a transaction-scoped setting, or has to roll back with the rest of the callback:

```typescript
import { sql } from 'kysely'

const deptUsers = await ctx.transaction(async (trx) => {
    await sql`SET LOCAL statement_timeout = '8s'`.execute(trx)
    return trx.tvf('get_department_users', { dept_id: 5 })
})
```

`SET LOCAL` is Postgres syntax and lasts until the transaction ends. Routine names on the `ctx.transaction` handle get the context's schema prefix, as `ctx.proc` does. The `scope.transaction` handle inside `impersonate()` passes names as given, like `scope.proc`. Kysely instances derived from the handle, such as `trx.withSchema(...)`, are plain Kysely and have no routine methods.

The handle's type is `TransactionScope<DB, Procs, Funcs, Tvfs>`, which is `Transaction<DB> & RoutineCalls<Procs, Funcs, Tvfs>`. A callback annotated `(trx: Transaction<DB>) => ...` still compiles.

On Postgres a failed `CALL` aborts the transaction, so `trx.proc` checks `pg_catalog.pg_proc` before running anything:

```mermaid
flowchart TD
    P["trx.proc(name)"] --> L{"pg_proc has a<br/>procedure named name?"}
    L -->|no| S["SELECT * FROM name(...)"]
    L -->|yes| C["CALL name(...)"]
    C --> F{"CALL resolves<br/>to a function?"}
    F -->|no| R["Procedure runs"]
    F -->|yes| A["42809, transaction<br/>aborted"]
```

`CALL` resolves to a function when one name is both kinds and the arguments match a function overload, or a function sits earlier on `search_path` than the procedure. The lookup matches on name only, so `trx.tvf` is the call that reaches the function in every case.


### Pinned Connections

`withConnection(fn)` keeps one pooled connection for the whole callback. Call `connection.discard()` when the session should not be reused, for example after a query on it timed out while it held a session-level lock. The SDK then closes that connection when the callback ends.

```typescript
await ctx.withConnection(async (db, connection) => {
    await sql`select pg_advisory_lock(${lockKey})`.execute(db)

    const [, err] = await attempt(() => syncPrices(db))

    if (err) {
        connection.discard()
        throw err
    }
})
```

A thrown error does not discard the connection by itself. `discard()` does nothing on SQLite. [The reference](/reference/sdk#pinned-connections) lists every case.


### Schema Scoping

#### `withSchema<SDB, SProcs, SFuncs, STvfs>(name)`

Derive a `Context` scoped to one schema. The derived context shares the parent's connection, pool, and lifecycle — `withSchema` is a typed wrapper over Kysely's own `withSchema`, not a new connection. Fresh generics describe the schema's tables and routines, so queries through the derived context are typed against that slice.

```typescript
interface AcctDB {
    invoices: { id: number; total: string }
}

const acct = ctx.withSchema<AcctDB>('accounting')

await acct.kysely.selectFrom('invoices').selectAll().execute()
// -> select * from "accounting"."invoices"

await acct.proc('rebuild_ledger', { year: 2026 })
// -> CALL "accounting"."rebuild_ledger"("year" => $1)

await acct.proc('billing.close_period')
// -> already qualified: caller's schema wins, no prefix added
```

Scoping composes through `transaction()` and `impersonate()`: the query builder on both, and the routine methods on the `ctx.transaction` handle, stay qualified against the derived schema. Routine methods on an impersonated scope pass names as given; see the `impersonate` row in the [reference page's schema scoping table](../reference/sdk.md#schema-scoping). Calling `withSchema` again replaces the schema rather than stacking (`ctx.withSchema('a').withSchema('b')` resolves against `b`). `connect()`/`disconnect()` on either instance affect both — one connection, N typed views.

Unqualified identifiers inside raw `` sql`…` `` fragments are **not** rewritten — they resolve against the connection default. Qualify raw SQL by hand or use the query builder. The qualifier is dialect pass-through: a schema on postgres/mssql, a database on mysql, an ATTACHed database name on sqlite.


### Stored Procedures, Functions & TVFs

Stored procedures, database functions, and table-valued functions get their own type-safe methods. Define your signatures as interfaces using `[Args, ReturnType]` tuples and pass them as extra generics:

```typescript
interface MyProcs {
    'get_users': [{ department_id: number; active: boolean }, User]
    'refresh_cache': void   // shorthand for [void, void]
}

interface MyFuncs {
    'calc_total': [{ order_id: number }, { total: number }]
    'get_version': void
}

interface MyTvfs {
    'get_department_users': [{ dept_id: number }, DeptUser]
    'split_string': [{ input: string; delimiter: string }, { value: string }]
}

const ctx = await createContext<MyDB, MyProcs, MyFuncs, MyTvfs>({ config: 'dev' })
await ctx.connect()

// Stored procedure — return type inferred from tuple
const users = await ctx.proc('get_users', { department_id: 1, active: true })

// Override return type when needed
const custom = await ctx.proc<'get_users', CustomUser>('get_users', { department_id: 1, active: true })

// Database function — return type inferred from tuple
const result = await ctx.func('calc_total', { order_id: 42 }, 'total')

// Override return type when needed
const custom2 = await ctx.func<'calc_total', { total: bigint }>('calc_total', { order_id: 42 }, 'total')

// Table-valued function — returns multiple rows like proc()
const deptUsers = await ctx.tvf('get_department_users', { dept_id: 5 })

// No-param variants
await ctx.proc('refresh_cache')
const ver = await ctx.func('get_version', 'v')
```

Parameter types control the call signature:

- **Object** → named params where the dialect supports it (MSSQL `@key =`, PG `key =>`), positional fallback on MySQL
- **Tuple** → always positional
- **void** → no params required

`proc()` and `func()` throw on SQLite, which has no stored procedure or function call support. `tvf()` is only available on MSSQL and PostgreSQL.

On PostgreSQL, `ctx.proc` outside a transaction runs `CALL` and, when that fails with 42809 or 42883 because the name is a function, retries as `SELECT * FROM name(...)`. Inside a transaction `trx.proc` decides up front instead; see [Transactions](#transactions).


#### Parameter handling and NULL semantics

The SDK serializes both `undefined` and `null` to SQL `NULL` when
building named-parameter `EXEC` / `CALL` statements. If a key is
present in the params object — regardless of whether the value is
`undefined` or `null` — the SDK emits `@key = NULL` (or the
dialect-specific equivalent). The SDK does NOT silently drop
`undefined` keys.

This is a deliberate convention. Mapping both JavaScript "no value"
shapes to a single wire-level meaning makes serialization predictable
through `JSON.stringify`, Zod's `.optional()`, and conditional spread
patterns. The cost is that you cannot rely on a SQL proc's `DEFAULT`
value through an optional Zod field — MSSQL applies `DEFAULT` only when
the parameter is *omitted from the call*, and the SDK never omits.

When authoring SDK call sites or domain wrappers that target MSSQL
procs with `DEFAULT` parameters, prefer one of:

```typescript
// A — encode the default in the validator.
const memoryFlags = z.object({
    wasInferred: z.boolean().default(false),
    wasObserved: z.boolean().default(false),
})

// B — omit the key entirely from the params object when "absent".
const params: Record<string, unknown> = { content: 'x' }
if (wasInferred !== undefined) {
    params.wasInferred = wasInferred
}
await ctx.proc('sp_Memory_Create', params)
```

If you are extending the SDK with a new dialect or proc-call code
path, preserve this contract: present-key-is-NULL, absent-key-is-omit.
See the user-facing reference at
[`docs/reference/sdk.md`](../reference/sdk.md#parameter-handling-and-null-semantics)
for the consumer-side narrative.


### ctx.noorm — Noorm Operations


#### Properties

| Property   | Type             | Description                             |
|------------|------------------|-----------------------------------------|
| `config`   | `Config`         | The resolved config object              |
| `settings` | `Settings`       | Project settings (paths, rules, stages) |
| `identity` | `Identity`       | Current operator identity               |

All three are read-only getters over the shared `ContextState`. There is no
`ctx.noorm.observer` — event subscription goes through the package-level
`noormObserver` export.


#### Schema Operations

##### `run.build(options?)`

Execute all SQL files in the schema directory.

```typescript
const result = await ctx.noorm.run.build({ force: true })
console.log(`Ran ${result.filesRun} files`)
```

##### `db.truncate()`

Wipe all data, keeping the schema intact.

```typescript
const result = await ctx.noorm.db.truncate()
console.log(`Truncated ${result.truncated.length} tables`)
```

##### `db.teardown()`

Drop all database objects except noorm tracking tables.

```typescript
const result = await ctx.noorm.db.teardown()
```

##### `db.previewTeardown()`

Preview what teardown would drop without executing.

```typescript
const preview = await ctx.noorm.db.previewTeardown()
```

##### `db.reset()`

Full rebuild: teardown + build. Resolves with the build's `BatchResult` and throws `ResetBuildError` when the rebuild does not succeed. Works on a database that has no tracking tables yet. Before it drops anything it checks the tracking schema and reads the schema directory, and throws if either fails.

```typescript
const { filesRun } = await ctx.noorm.db.reset()
```


#### File Runner

`file`, `files`, `dir` and `build` create or migrate the tracking tables before they run. With
`dryRun` or `preview` they write nothing: a database with no tracking tables passes, and tables
that need a migration throw `tracking tables are at schema version N and this version needs M. A dry run does not migrate them: run a command without --dry-run first, such as "noorm change history".`
The message uses the CLI's wording; from the SDK, call the method once without `dryRun`. The
`changes` writes (`apply`, `revert`, `ff`, `next`, `rewind`) follow the same rule.

##### `run.file(filepath, options?)`

Execute a single SQL file.

```typescript
await ctx.noorm.run.file('seeds/test-data.sql')
await ctx.noorm.run.file('/absolute/path/to/seed.sql')
```

##### `run.files(filepaths, options?)`

Execute multiple SQL files sequentially.

```typescript
await ctx.noorm.run.files([
    'functions/utils.sql',
    'triggers/audit.sql',
])
```

##### `run.dir(dirpath, options?)`

Execute all SQL files in a directory.

```typescript
await ctx.noorm.run.dir('seeds/')
```

##### `run.discover(dirpath?)`

Discover SQL files in a directory. Defaults to the configured SQL directory.

```typescript
const files = await ctx.noorm.run.discover('db/sql/')
```

##### `run.preview(filepaths, output?)`

Preview SQL files — render templates without executing.

```typescript
const results = await ctx.noorm.run.preview(['db/sql/001.sql', 'db/sql/002.sql'])
```


#### Changes

##### `changes.apply(name, options?)`

Apply a specific change.

```typescript
const result = await ctx.noorm.changes.apply('2024-01-15-add-users')
```

##### `changes.revert(name, options?)`

Revert a specific change.

```typescript
const result = await ctx.noorm.changes.revert('2024-01-15-add-users')
```

##### `changes.ff()`

Apply all pending changes.

```typescript
const result = await ctx.noorm.changes.ff()
console.log(`Applied ${result.executed} changes`)
```

##### `changes.status()`

Get status of all changes.

```typescript
const changes = await ctx.noorm.changes.status()
for (const cs of changes) {
    console.log(`${cs.name}: ${cs.status}`)
}
```

##### `changes.pending()`

Get only pending changes.

```typescript
const pending = await ctx.noorm.changes.pending()
```

##### `changes.history(limit?)`

Get execution history.

```typescript
const history = await ctx.noorm.changes.history(10)
for (const record of history) {
    console.log(`${record.name}: ${record.status} at ${record.executedAt}`)
}
```

##### Scaffold Methods

These methods work offline (no database connection required) and manage change directories on disk.

##### `changes.create(options)`

Create a new change directory with change/ and revert/ folders.

```typescript
const change = await ctx.noorm.changes.create({ description: 'add-user-roles' })
```

##### `changes.addFile(change, folder, options)`

Add a file to a change.

```typescript
const updated = await ctx.noorm.changes.addFile(change, 'change', {
    name: 'add-role-column',
    type: 'sql',
})
```

##### `changes.removeFile(change, folder, filename)`

Remove a file from a change.

```typescript
await ctx.noorm.changes.removeFile(change, 'change', '001_add-role-column.sql')
```

##### `changes.renameFile(change, folder, oldFilename, newDescription)`

Rename a file in a change.

```typescript
await ctx.noorm.changes.renameFile(change, 'change', '001_old.sql', 'new-name')
```

##### `changes.reorderFiles(change, folder, newOrder)`

Reorder files in a change folder.

```typescript
await ctx.noorm.changes.reorderFiles(change, 'change', ['002_b.sql', '001_a.sql'])
```

##### `changes.delete(change)`

Delete a change directory from disk.

```typescript
await ctx.noorm.changes.delete(change)
```

##### `changes.discover()`

Discover all changes on disk.

```typescript
const changes = await ctx.noorm.changes.discover()
```

##### `changes.parse(name)`

Parse a single change from disk by name.

```typescript
const change = await ctx.noorm.changes.parse('2024-01-15-add-users')
```

##### `changes.validate(change)`

Validate a change's structure. Throws `ChangeValidationError` if invalid.

```typescript
ctx.noorm.changes.validate(change)
```


#### Explore

##### `db.listTables()`

List all tables in the database.

```typescript
const tables = await ctx.noorm.db.listTables()
for (const table of tables) {
    console.log(`${table.name}: ${table.columnCount} columns`)
}
```

##### `db.describeTable(name, schema?)`

Get detailed information about a table.

```typescript
const detail = await ctx.noorm.db.describeTable('users')
if (detail) {
    for (const col of detail.columns) {
        console.log(`${col.name}: ${col.dataType}`)
    }
}
```

##### `db.overview()`

Get database overview with counts of all object types.

```typescript
const overview = await ctx.noorm.db.overview()
console.log(`Tables: ${overview.tables}, Views: ${overview.views}`)
```


#### Locks

##### `lock.acquire(options?)`

Acquire a database lock. `acquire`, `withLock` and `release` are gated on the config's
`lock:acquire` permission: `viewer` is denied, `operator` and `admin` are allowed. The check
runs before the tracking tables are created.

```typescript
const lock = await ctx.noorm.lock.acquire({ timeout: 60000 })
```

##### `lock.release()`

Release the current lock.

```typescript
await ctx.noorm.lock.release()
```

##### `lock.status()`

Get current lock status. `status` has no permission gate and never creates or migrates the
tracking tables. It throws on a config hidden from the channel, and on tables that need a
migration (`... Reading lock status does not migrate them: a role that can write must run a command once first.`). It deletes an expired lock only for a caller with `lock:acquire`.

```typescript
const status = await ctx.noorm.lock.status()
if (status.isLocked) {
    console.log(`Locked by ${status.lock.lockedBy}`)
}
```

##### `lock.withLock(fn, options?)`

Execute an operation with automatic lock acquisition and release.

```typescript
await ctx.noorm.lock.withLock(async () => {
    await ctx.noorm.run.build()
    await ctx.noorm.changes.ff()
})
```

##### `lock.forceRelease()`

Force release any database lock regardless of ownership. Returns a
`ForceReleaseResult` — whether a lock was released, and who held it. Gated on the
config's `lock:force` permission: `viewer` is denied outright, and
`operator`/`admin` need `yes: true` (or `NOORM_YES`).

```typescript
const { released, holder } = await ctx.noorm.lock.forceRelease()
```


#### Templates

##### `templates.render(filepath)`

Render a template file without executing.

```typescript
const result = await ctx.noorm.templates.render('db/sql/001_users.sql.tmpl')
console.log(result.sql)
```


#### Secrets

##### `secrets.get(key)`

Get a config-scoped secret.

```typescript
const apiKey = ctx.noorm.secrets.get('API_KEY')
```


#### Vault

Encrypted team secrets stored in the database. All operations require a connection. Operations that decrypt secrets require the user's private key.

##### `vault.init()`

Initialize the vault for this database.

```typescript
const vaultKey = await ctx.noorm.vault.init()
```

##### `vault.status()`

Get vault status.

```typescript
const status = await ctx.noorm.vault.status()
```

##### `vault.set(key, value, privateKey)`

Set a vault secret.

```typescript
await ctx.noorm.vault.set('API_KEY', 'sk-live-...', privateKey)
```

##### `vault.get(key, privateKey)`

Get a vault secret by key. Returns `null` if not found or no vault access.

```typescript
const value = await ctx.noorm.vault.get('API_KEY', privateKey)
```

##### `vault.getAll(privateKey)`

Get all vault secrets.

```typescript
const all = await ctx.noorm.vault.getAll(privateKey)
```

##### `vault.list()`

List all vault secret keys without decrypting values.

```typescript
const keys = await ctx.noorm.vault.list()
```

##### `vault.delete(key)`

Delete a vault secret.

```typescript
const deleted = await ctx.noorm.vault.delete('OLD_KEY')
```

##### `vault.exists(key)`

Check if a vault secret exists.

```typescript
const exists = await ctx.noorm.vault.exists('API_KEY')
```

##### `vault.propagate(privateKey)`

Propagate vault key to all users without access.

```typescript
const result = await ctx.noorm.vault.propagate(privateKey)
```

##### `vault.copy(destConfig, keys, privateKey, options?)`

Copy vault secrets to another config's database.

```typescript
const result = await ctx.noorm.vault.copy(destConfig, ['API_KEY'], privateKey)
```


#### Utilities

##### `utils.checksum(filepath)`

Compute SHA-256 checksum for a file.

```typescript
const checksum = await ctx.noorm.utils.checksum('db/sql/001_users.sql')
```

##### `utils.testConnection()`

Opens a throwaway connection to the target database and immediately tears it
down. Returns `{ ok, error? }` — failure as data, not an exception, which is a
deliberate carve-out from the SDK's throwing convention.

```typescript
const result = await ctx.noorm.utils.testConnection()
if (!result.ok) {
    console.error('Connection failed:', result.error)
}
```

This probes the *target* database, so it fails when the database does not exist
yet. Setup flows that only need to verify credentials call the core
`testConnection(config, { testServerOnly: true })` from
`src/core/connection/factory.ts` directly — the namespace method takes no
options.


#### Transfer

##### `transfer.to(destConfig, options?)`

Transfer data from this context's database to a destination.

```typescript
const source = await createContext({ config: 'staging' })
const dest = await createContext({ config: 'dev' })
await source.connect()
await dest.connect()

const result = await source.noorm.transfer.to(dest.noorm.config, {
    tables: ['users', 'posts'],
    onConflict: 'skip',
})

await source.disconnect()
await dest.disconnect()
```

##### `transfer.plan(destConfig, options?)`

Generate a transfer plan without executing.

```typescript
const plan = await source.noorm.transfer.plan(dest.noorm.config)
console.log(`${plan.estimatedRows} rows across ${plan.tables.length} tables`)
```


#### DT File Operations

##### `dt.exportTable(tableName, filepath, options?)`

Export a table to a .dt file. Extension determines format: `.dt`, `.dtz` (gzipped), `.dtzx` (encrypted).

```typescript
const result = await ctx.noorm.dt.exportTable('users', './exports/users.dtz')
```

##### `dt.importFile(filepath, options?)`

Import a .dt file into the connected database.

```typescript
const result = await ctx.noorm.dt.importFile('./exports/users.dtz', {
    onConflict: 'skip',
})
```


#### Event Subscriptions

Subscribe to core events via the process-global `noormObserver` bus. It is a
singleton, not per-context: if a process calls `createContext()` more than once,
every context's events flow through it.

```typescript
import { noormObserver } from '@noormdev/sdk'

noormObserver.on('file:after', (event) => {
    console.log(`Executed ${event.filepath} in ${event.durationMs}ms`)
})

noormObserver.on('change:complete', (event) => {
    console.log(`Change ${event.name} (${event.direction}): ${event.status}`)
})
```

Event names and payload types are exported as `NoormEventNames` and `NoormEvents`
(both from `src/core/observer.ts`, which is the authoritative payload list).

After `connect()` returns, a pool failure has no `connect()` caller to report to, so it arrives as `connection:error` with a `phase`: `idle` (PostgreSQL, MySQL), `checked-out` (PostgreSQL), or `login` (PostgreSQL, MySQL, MSSQL). `login` is a physical connect the pool makes after its first successful one, such as a replacement connection whose credential has expired. The query that needed the connection still rejects to its caller. [Pool connection failures](/reference/sdk#pool-connection-failures) lists the fixed messages.

Multi-context filtering is only possible on the events that actually carry
`configName` — `file:before`, `run:*`, `lock:*`, `db:*`, `secret:*`,
`connection:*`, `sql-terminal:*`, `identity:synced`. Notably `file:after`,
`change:*`, and `build:*` do **not**, so a process juggling several configs
cannot attribute those to one of them.


## Use Cases


### Test Suites (Jest/Vitest)

```typescript
import { createContext, Context } from '@noormdev/sdk'

describe('User API', () => {
    let ctx: Context

    beforeAll(async () => {
        ctx = await createContext({ config: 'test', requireTest: true })
        await ctx.connect()
        await ctx.noorm.db.reset()  // Clean slate
    })

    afterAll(async () => {
        await ctx.disconnect()
    })

    beforeEach(async () => {
        await ctx.noorm.db.truncate()  // Wipe between tests
    })

    it('creates a user', async () => {
        await ctx.kysely
            .insertInto('users')
            .values({ name: 'Alice' })
            .execute()
        const rows = await ctx.kysely
            .selectFrom('users')
            .selectAll()
            .execute()
        expect(rows).toHaveLength(1)
    })
})
```


### Scripts and Tooling

```typescript
import { createContext } from '@noormdev/sdk'

// Data export script
const ctx = await createContext({ config: 'prod' })
await ctx.connect()

const users = await ctx.kysely
    .selectFrom('users')
    .selectAll()
    .where('active', '=', true)
    .execute()
await writeJson('users-export.json', users)

await ctx.disconnect()
```


### Type Generation

```typescript
import { createContext } from '@noormdev/sdk'

const ctx = await createContext({ config: 'dev' })
await ctx.connect()

const tables = await ctx.noorm.db.listTables()
for (const table of tables) {
    const detail = await ctx.noorm.db.describeTable(table.name)
    generateTypeDefinition(detail)
}

await ctx.disconnect()
```


### CI/CD Pipeline

```typescript
import { createContext } from '@noormdev/sdk'

const ctx = await createContext({ config: process.env.DB_CONFIG })
await ctx.connect()

// Test connection
const test = await ctx.noorm.utils.testConnection()
if (!test.ok) {
    console.error('Database not available:', test.error)
    process.exit(1)
}

// Apply changes with lock
await ctx.noorm.lock.withLock(async () => {
    await ctx.noorm.changes.ff()
})

await ctx.disconnect()
```


## Error Handling

SDK methods throw named, `instanceof`-matchable errors and let them propagate — no `[value, error]`
tuples on the `ctx.noorm.*` surface. Wrap a call in `attempt()` (from `@logosdx/utils`) only when
you'll do something with the error (translate, recover, observe, knowingly ignore); otherwise let it
propagate. Never use try-catch. Carve-outs that don't follow that pattern:
`ctx.noorm.utils.testConnection()` returns `{ ok, error? }` by design (failure as data, not an
exception); `ctx.transaction(...)` callbacks must throw to trigger Kysely's rollback.

```typescript
import { attempt } from '@logosdx/utils'
import {
    createContext,
    RequireTestError,
    ProtectedConfigError,
    LockAcquireError,
    DatabaseConnectionError,
} from '@noormdev/sdk'

// attempt() used deliberately — inspect the named error and react.
const [ctx, err] = await attempt(() => createContext({ config: 'prod', requireTest: true }))
if (err instanceof RequireTestError) {
    console.error('Cannot use production config in tests')
}

const [, connectErr] = await attempt(() => ctx.connect())
if (connectErr instanceof DatabaseConnectionError) {
    console.error(connectErr.message, connectErr.serverCode)
}

const [, truncateErr] = await attempt(() => ctx.noorm.db.truncate())
if (truncateErr instanceof ProtectedConfigError) {
    console.error('Denied by the config\'s access role, or needs confirmation the SDK can\'t give')
}

const [, lockErr] = await attempt(() => ctx.noorm.lock.acquire())
if (lockErr instanceof LockAcquireError) {
    console.error(`Lock held by ${lockErr.holder}`)
}
```


## Headless/CI Mode


### CLI Commands

Every `noorm` subcommand runs as a non-interactive CLI by default — there is no `--headless` flag, no mode detection, no CI heuristic. The interactive Ink/React TUI lives behind a dedicated `noorm ui` subcommand. Subcommands are space-separated (the old `change/ff` slash notation is gone):

```bash
# Build schema
noorm run build --config dev

# Fast-forward changes
noorm change ff --config dev

# Apply single change
noorm change run 2024-01-15-add-users --config dev

# Truncate database
noorm db truncate --config test

# JSON output for scripting
noorm change ff --config dev --json | jq '.status'
```


### Common CLI Routes

| Command | Description |
|---------|-------------|
| `run build` | Build schema from SQL files |
| `run file <path>` | Run single SQL file |
| `run dir <path>` | Run all files in directory |
| `run preview <path>` | Render a `.sql.tmpl` without executing |
| `run inspect <path>` | Inspect template context |
| `db truncate` | Truncate all tables |
| `db teardown` | Drop all objects |
| `db explore` | Database overview |
| `db explore tables` | List tables |
| `db explore tables detail <name>` | Describe a table |
| `db transfer` | DB-to-DB / export / import (`--to`, `--export`, `--import`) |
| `change list` | List change status (bare `noorm change` renders help) |
| `change ff` | Apply pending changes |
| `change next` | Apply the next pending change(s) |
| `change rewind <name>` | Revert applied changes back to and including `<name>` |
| `change run <name>` | Apply single change |
| `change revert <name>` | Revert single change |
| `change history` | Execution history |
| `lock status` | Lock status |
| `lock acquire` | Acquire lock |
| `lock release` | Release lock |
| `lock force` | Force-release a lock |
| `vault init` / `set` / `list` / `rm` / `cp` / `propagate` | Encrypted team-secret store |
| `info` | Project, schema, identity, and connection summary |
| `sql "<query>"` | Execute a raw SQL query |

Append `--help` to any command to see its arguments, options, and curated examples — citty renders help natively.


### GitHub Actions Example

```yaml
name: Database Changes
on:
  push:
    branches: [main]

jobs:
  migrate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: '20'
      - run: npm ci
      - name: Apply changes
        run: |
          npx noorm change ff --config ${{ vars.DB_CONFIG }}
        env:
          NOORM_CONNECTION_HOST: ${{ secrets.DB_HOST }}
          NOORM_CONNECTION_PASSWORD: ${{ secrets.DB_PASSWORD }}
```

Only `NOORM_*` variables are read — a bare `DB_HOST` is ignored. See
[CI/CD Integration](./ci.md) for the full variable list.


## TypeScript Support

The SDK is fully typed. Use generics for type-safe Kysely access:

```typescript
interface Database {
    users: {
        id: number
        name: string
        email: string
    }
    posts: {
        id: number
        user_id: number
        title: string
    }
}

const ctx = await createContext<Database>({ config: 'dev' })
await ctx.connect()

// ctx.kysely is now Kysely<Database> - full type safety
const users = await ctx.kysely
    .selectFrom('users')
    .select(['id', 'name'])       // Autocomplete works
    .where('email', '=', email)   // Type-checked
    .execute()
```
