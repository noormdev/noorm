# Schema Files and Changes


Where SQL goes in a noorm project and why. Read this before adding a table, altering a column, writing seed data, or creating a change.


## Table of Contents

1. [Layout](#layout)
2. [What each directory is for](#what-each-directory-is-for)
3. [Which directory gets this edit](#which-directory-gets-this-edit)
4. [Anatomy of a change](#anatomy-of-a-change)
5. [Manifests](#manifests)
6. [Templates](#templates)
7. [Workflow for a schema edit](#workflow-for-a-schema-edit)
8. [Worked examples](#worked-examples)
9. [Checks before you finish](#checks-before-you-finish)


---


## Layout


    project/
    ├── .noorm/
    │   └── settings.yml     # paths.sql, paths.changes, build.include/exclude
    └── db/
        ├── sql/             # what the schema IS: the current state
        ├── changes/         # how an EXISTING database gets to that state
        ├── AGENTS.md        # the user's steering for this directory; read it first
        └── CLAUDE.md        # imports AGENTS.md


`noorm init` writes `paths.sql: ./db/sql` and `paths.changes: ./db/changes` into `.noorm/settings.yml`. Projects created before that have `./sql` and `./changes` written in their `paths`, and a settings file with no `paths` key means the `db/` paths.

Read `.noorm/settings.yml` before creating or moving a file. Never create a second `sql/` or `changes/` beside the configured ones: noorm does not read them, so their files never run.


---


## What each directory is for


| | `sql/` | `changes/` |
|---|---|---|
| Describes | What the schema is now | How a database that already exists gets there |
| Run by | `noorm run build` | `noorm change ff`, `change run`, `change revert` |
| Target | An empty database | A database in the state before the change |
| Executes | Every file whose rendered checksum changed, in sorted path order | Each change once, recorded in the database |
| Keeps history | No | Yes, that is its job |


### Rules for `sql/`

- Only statements that create the current state: `CREATE TABLE IF NOT EXISTS`, views, functions, procedures and triggers in their rerunnable form, `CREATE INDEX IF NOT EXISTS`, seed `INSERT`s, grants. The forms differ by database: see [Guards by dialect](#guards-by-dialect).
- This is the only place an object is defined. Changes list these files in a manifest instead of copying them.
- Write every file so it can run again without an error or a duplicate row. Builds can then be rerun, and a change can list the file.
- Declare each column and constraint once, inline in its `CREATE TABLE`. Adding a column means editing that statement.
- Never put in `sql/`:
    - `ALTER` of a table this directory creates
    - `DROP TABLE`, even before a `CREATE TABLE`: a rerun would delete the data
    - a file that exists only to retire an object
    - `UPDATE` or backfills of existing rows
    - comments about history ("added in v2")

A table whose definition is spread over a `CREATE` and later `ALTER`s cannot be read without replaying them.

A guard makes a file safe to rerun. It does not apply an edit to a table that already exists: `CREATE TABLE IF NOT EXISTS` skips that table, the build reports success, and the new column is missing. Every edit to an existing table therefore needs an `ALTER` in a change.

`sql/` is for fresh databases: CI, tests, a new developer's machine. Do not use `noorm run build` to update a database that already holds data. Existing databases move with `noorm change ff`.


### Rules for `changes/`

- Everything that turns an existing database into the current state: manifests that list net-new `sql/` files, plus `ALTER`, `DROP`, backfills, data fixes, type changes and constraint additions on live tables.
- Make every statement safe to run twice (see [Guards by dialect](#guards-by-dialect); the examples below are PostgreSQL). `noorm run build` records no change history, so the first `change ff` on a freshly built database replays every change in the folder, and a statement that is not safe to run twice fails there.
- Write a `revert/` for each change.
- Never edit a change that has been applied anywhere. Databases that already ran it keep the old body and the rest run the new one, so environments drift apart. Add a new change instead. The one exception is adding a prerequisite file to an older manifest (see [When a listed file changes later](#when-a-listed-file-changes-later)). `change ff` skips applied changes; `noorm change run <name>` re-executes an edited one on the one database you point it at.


### Guards by dialect


Use the `Create` and `Insert` rows in `sql/`, and all of them in `changes/`.


| Statement | PostgreSQL | MySQL 8 | SQL Server | SQLite |
|---|---|---|---|---|
| Create table | `CREATE TABLE IF NOT EXISTS` | `CREATE TABLE IF NOT EXISTS` | `IF OBJECT_ID('dbo.t', 'U') IS NULL CREATE TABLE ...` | `CREATE TABLE IF NOT EXISTS` |
| Add column | `ADD COLUMN IF NOT EXISTS` | Check `information_schema.columns` first | `IF COL_LENGTH('dbo.t', 'c') IS NULL ALTER TABLE ... ADD ...` | No guard |
| Drop column | `DROP COLUMN IF EXISTS` | Check `information_schema.columns` first | `DROP COLUMN IF EXISTS` | No guard |
| Create index | `CREATE INDEX IF NOT EXISTS` | Check `information_schema.statistics` first | `IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE ...)` | `CREATE INDEX IF NOT EXISTS` |
| Create view | `CREATE OR REPLACE VIEW` | `CREATE OR REPLACE VIEW` | `CREATE OR ALTER VIEW` | `DROP VIEW IF EXISTS`, then `CREATE VIEW` |
| Create function, procedure, trigger | `CREATE OR REPLACE` | `DROP ... IF EXISTS`, then `CREATE` | `CREATE OR ALTER` | Triggers only: `DROP TRIGGER IF EXISTS`, then `CREATE TRIGGER` |
| Insert seed row | `INSERT ... ON CONFLICT DO NOTHING` | `INSERT ... ON DUPLICATE KEY UPDATE` | `INSERT ... SELECT ... WHERE NOT EXISTS (...)` | `INSERT ... ON CONFLICT DO NOTHING` |
| Drop table or view | `DROP ... IF EXISTS` | `DROP ... IF EXISTS` | `DROP ... IF EXISTS` | `DROP ... IF EXISTS` |

- MySQL and SQL Server reject the PostgreSQL forms of `ADD COLUMN IF NOT EXISTS` and `CREATE INDEX IF NOT EXISTS` as syntax errors.
- On MySQL, declare a new table's indexes inline in its `CREATE TABLE`, where the table's guard covers them. Adding an index to a MySQL table that already exists is an edit to that table: put a checked `CREATE INDEX` in the change.
- MySQL runs one statement per file, and that affects two patterns:
    - A routine or trigger needs its `DROP ... IF EXISTS` in its own file that sorts before the `CREATE`. List both in the manifest. After you edit the routine, a plain `run build` on a built database skips the unchanged `DROP` file and the `CREATE` fails with `already exists`. Use the change there, or `run build --force` on a disposable database.
    - An `information_schema` check needs a temporary procedure, because MySQL allows `IF` only inside a stored program. Use four files in the change: `001` `DROP PROCEDURE IF EXISTS`, `002` `CREATE PROCEDURE` with `IF NOT EXISTS (SELECT ... FROM information_schema...) THEN ALTER TABLE ...; END IF;`, `003` `CALL`, `004` `DROP PROCEDURE IF EXISTS`.
- Do not use `CREATE FUNCTION`, `PROCEDURE`, `TRIGGER` or `VIEW` with `IF NOT EXISTS`. It skips an object that exists, so edits never land.
- `ON CONFLICT` and `ON DUPLICATE KEY` need a primary key or unique constraint on the column that identifies the row.
- PostgreSQL has no `CREATE TYPE IF NOT EXISTS`. Check `pg_type` in a `DO` block.
- `RENAME COLUMN` has no guard. Check the catalog for the old name first. SQLite has no way to check it in a script.
- SQLite has no guard for `ADD COLUMN`, so a change that adds one fails on any table that already has the column. See [When a listed file changes later](#when-a-listed-file-changes-later).


---


## Which directory gets this edit


Every edit to `sql/` that changes what a built database contains ships with a change that brings an already-built database to the same state. Edit `sql/` first (the target), then write the change.


| Edit | `sql/` | `changes/<name>/change/` |
|---|---|---|
| New table | `CREATE TABLE IF NOT EXISTS` in its own file | A `.txt` manifest naming that file |
| New column | Add it to that table's `CREATE TABLE` | `ALTER TABLE ... ADD COLUMN IF NOT EXISTS`, plus a backfill if rows need a value |
| Drop or rename a column | Remove or rename it in the `CREATE TABLE` | `ALTER TABLE ... DROP / RENAME COLUMN` |
| New or edited view, function, procedure, trigger | Edit its file, in the rerunnable form for the dialect | A `.txt` manifest naming that file |
| New index or type | Its own guarded `CREATE` statement | A `.txt` manifest naming the file that declares it. On MySQL, a checked `CREATE INDEX` |
| New seed row | Add it to the idempotent seed file or its data file | A `.txt` manifest naming the seed file |
| Bad data in existing rows | Nothing | `UPDATE` |
| Remove an object | Delete its file | `DROP ... IF EXISTS` |


---


## Anatomy of a change


    db/changes/2026-10-19-add-user-bio/
    ├── change/
    │   ├── 001_add-bio-column.sql
    │   └── 002_rebuild-views.txt
    ├── revert/
    │   └── 001_drop-bio-column.sql
    └── changelog.md


- Scaffold with `noorm change add <description>`. It creates the dated folder under `paths.changes` with comment-only stubs. Replace the comments with SQL.
- `change/` and `revert/` hold `.sql`, `.sql.tmpl` and `.txt` files. They run in filename order, so keep the `NNN_` prefix zero-padded to three digits.
- `revert/` also runs in forward order (`001`, then `002`). Number the revert files in the order the undo has to happen.
- `changelog.md` says why the change exists. The diff already shows what it does.
- A change whose files contain only comments or placeholders is rejected.
- A folder under `changes/` with neither `change/` nor `revert/` is not a change and is ignored, so shared fragments and archives can live beside the real ones.


---


## Manifests


A `.txt` file in `change/` or `revert/` runs existing `sql/` files in place instead of copying their SQL into the change. Use one for everything net new, tables included, and to re-create an edited view, function, procedure or trigger. Copying the DDL into the change leaves two definitions that drift apart.


    # db/changes/2026-10-19-add-invoices/change/001_invoices.txt
    01_tables/03_invoice.sql
    02_views/02_unpaid_invoices.sql


    # db/changes/2026-10-19-widen-name/change/003_rebuild-views.txt
    views/active_users.sql
    functions/get_user_stats.sql


- One path per line, relative to `paths.sql` (`views/active_users.sql`, not `db/sql/views/active_users.sql`). Blank lines and lines starting with `#` are ignored.
- Lines run in file order. The manifest sorts among the other change files by filename, so `001_rebuild.txt` runs before `002_alter.sql`.
- A missing file makes the change unreadable. `noorm change ff` stops at that change and exits non-zero (1, or 3 when earlier changes in the batch applied) with the missing path in the message, `change list` shows it as `failed`, and `change run <name>` reports the same error. If the change already ran, it keeps its status and `ff` only warns. A manifest with no path lines is treated the same way.
- A manifest runs the referenced file's current content, not its content when the change was written. A change still pending on a lagging database, or replayed after a build, executes today's definition.
- Because of that, list only files that are safe to run again. If a listed table file has no guard, add the guard in `sql/`; do not copy the table into the change.
- A path listed more than once across a change's manifests runs once, at its first position.
- A manifest in `revert/` rebuilds the current `sql/` definition. It cannot restore an older definition of a view or function; write that older `CREATE OR REPLACE` inline in the revert file.


A table change that a dependent view blocks:


    change/
    ├── 001_drop-dependent-views.sql     # DROP VIEW IF EXISTS active_users;
    ├── 002_widen-name-column.sql        # ALTER TABLE users ALTER COLUMN name TYPE VARCHAR(200);
    └── 003_rebuild-views.txt            # views/active_users.sql


### When a listed file changes later


Suppose one change creates `invoice` from `01_tables/03_invoice.sql`, and a later edit adds a column to that file. Each database takes its own path to the same table:


| Database | The change that creates the table | The later `ALTER` change |
|---|---|---|
| Already ran the first change | Skipped | Adds the column |
| Ran neither change | Creates the table with the column | Must do nothing |
| Built fresh from `sql/` | Must do nothing | Must do nothing |


- Guard the `ALTER`, so it does nothing where the column already exists.
- Skip the `ALTER` only if no database has the table yet, from a change or from a build. A database built from the older file has the table but no record of the change, so `ff` runs the manifest, the guard skips the table, and the column never arrives.
- If the edit makes the file depend on a newer object, such as a foreign key to a table that a later change creates, the older change fails on a database that is behind: the newer table does not exist yet. List the newer table's file first in the older manifest. This is the one safe edit to an applied change, because `ff` skips it where it ran and every listed file is guarded.
- On SQLite the `ALTER` cannot be guarded. It fails with `duplicate column name` on a database that ran neither change, and on a fresh build. `ff` records the change as `failed`, stops before the later changes, and skips the failed one from then on. Run `noorm change ff` on every existing SQLite database before you edit a table file that a pending change lists.


---


## Templates


A `.sql.tmpl` file is rendered by Eta before it runs, with any `.json`, `.yml`, `.csv` or `.dt` file in the same directory loaded onto `$`. Syntax, helpers and context are in `references/templates.md`.

Reach for a template when any of these holds:

| Situation | Template shape |
|---|---|
| Rows come from data: lookups, enums, roles, feature flags, cron schedules | Keep the data in `roles.yml` beside the template and loop over `$.roles` |
| Three or more statements differ only by a name or value: grants, audit triggers, per-table indexes | Loop over a list in a data file, or call a function from `$helpers.ts` |
| A value differs by environment: stage, test flag, host | Branch on `$.config.name` (a config named `prod` is the `prod` stage) or `$.config.isTest`, or read `$.env` |
| A value is secret | Read `$.secrets.KEY`. Never write a secret into a plain `.sql` file |
| The same fragment appears in several files | `$.include()` it |

Use plain `.sql` when none applies. A template with no variables is noise.

- Quote every interpolated value with `$.quote()`. Data files are not trusted input.
- Templates work in `sql/` and in `change/` and `revert/`. In a change folder a template reads the data files beside it, and those `.json`, `.yml` and `.csv` files are not run as change files.
- In `sql/` the checksum covers the rendered output, so editing a data file re-runs the template on the next build. `$.now()` and `$.uuid()` change the output every build, so a file that calls them runs every build. A change's data files sit outside the change's checksum.
- Check the output with `noorm run preview <file>` before running it.


A hand-written list like this:


    INSERT INTO role (name) VALUES ('admin');
    INSERT INTO role (name) VALUES ('editor');
    INSERT INTO role (name) VALUES ('viewer');


becomes data plus a template:


    # db/sql/10_seeds/roles.yml
    - admin
    - editor
    - viewer

    -- db/sql/10_seeds/001_roles.sql.tmpl
    -- {% for (const name of $.roles) { %}
    INSERT INTO role (name) VALUES ({%~ $.quote(name) %}) ON CONFLICT DO NOTHING;
    -- {% } %}


---


## Workflow for a schema edit


1. Read `.noorm/settings.yml` for `paths.sql` and `paths.changes`. Read `db/AGENTS.md` for the user's own rules.
2. Edit the target state in `sql/`. Columns and constraints go inline in `CREATE TABLE`.
3. `noorm change add <description>` to scaffold the change folder.
4. List every net-new `sql/` file in a `change/NNN_*.txt` manifest, along with any view, function, procedure or trigger that has to be re-created. Delete the scaffolded `change/001_*.sql` stub if nothing goes in it.
5. For edits to existing tables and rows, write `change/NNN_*.sql`: guarded `ALTER`s and backfills that move an existing database to the new `sql/` state.
6. Write `revert/NNN_*.sql` that undoes the change, numbered in the order the undo runs.
7. Fill in `changelog.md`.
8. Verify (see below), then commit `sql/` and the change together.


---


## Worked examples


### A new table


Add an `invoice` table (PostgreSQL). The table is defined in `sql/`, and the change only points at it.


    -- db/sql/01_tables/003_invoice.sql
    CREATE TABLE IF NOT EXISTS invoice (
        id SERIAL PRIMARY KEY,
        user_id INTEGER NOT NULL REFERENCES users (id)
    );
    CREATE INDEX IF NOT EXISTS invoice_user_ix ON invoice (user_id);


    # db/changes/2026-10-18-add-invoice/change/001_invoice.txt
    01_tables/003_invoice.sql


    -- db/changes/2026-10-18-add-invoice/revert/001_drop-invoice.sql
    DROP TABLE IF EXISTS invoice;


### A new column


Add a `bio` column to `users` (PostgreSQL).


    -- db/sql/01_tables/001_users.sql
    CREATE TABLE IF NOT EXISTS users (
        id SERIAL PRIMARY KEY,
        name TEXT NOT NULL,
        bio TEXT NOT NULL DEFAULT ''
    );


    -- db/changes/2026-10-19-add-user-bio/change/001_add-bio-column.sql
    ALTER TABLE users ADD COLUMN IF NOT EXISTS bio TEXT NOT NULL DEFAULT '';


    -- db/changes/2026-10-19-add-user-bio/revert/001_drop-bio-column.sql
    ALTER TABLE users DROP COLUMN IF EXISTS bio;


    # db/changes/2026-10-19-add-user-bio/changelog.md
    Profiles need a short bio. Default is empty so existing rows stay valid.


The `ALTER` is in the change and the column is declared once, inline, in `sql/`. The reverse placements are the usual mistake: the `ALTER` in `sql/`, or the column only in the change.


---


## Checks before you finish


- A fresh database built from `sql/` and a database built from the previous commit then moved with `noorm change ff` end up with the same schema. This is the test of the pairing rule.
- `noorm run build --dry-run` and `noorm change ff --dry-run` render every file, templates and manifests included, to `tmp/` and execute nothing. `change ff --dry-run` still reads the change tracking tables to decide what is pending. Neither creates tracking tables on a database that has none; every change is then pending.
- `noorm run build --force` succeeds a second time on a disposable database, so every `sql/` file is safe to run again.
- `sql/` contains no `ALTER`, `DROP TABLE` or backfill.
- No `CREATE` that `sql/` defines was copied into a change.
- Seed lists, grants and repeated statements went through a template.
- No file landed outside the configured `paths`.
- No change shows `failed` in `noorm change list` because of a manifest that names a file `sql/` no longer has. Deleting or renaming a `sql/` file breaks every unapplied change that lists it.
