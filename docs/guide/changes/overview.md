# Changes


A change takes a database that already exists to the schema in `db/sql/`. noorm runs each change once per database and records the result.

```bash
noorm change add order-status
```

```
Created: 2026-10-20-order-status
  /home/dana/orders/db/changes/2026-10-20-order-status
```

```
db/changes/2026-10-20-order-status/
├── change/
│   └── 001_order-status.sql
├── revert/
│   └── 001_order-status.sql
└── changelog.md
```

Each `.sql` file starts as one comment line. Replace it with SQL, as [Add a column](/guide/changes/add-a-column) does for this change. In the TUI, press `g` from home, then `a`.


## What is in a change folder?


| Path | Holds | Read by |
|---|---|---|
| `change/` | forward scripts | `change run`, `ff`, `next` |
| `revert/` | rollback scripts | `change revert`, `rewind` |
| `changelog.md` | why the change exists | people. noorm records only that it exists |

Files in `change/` and `revert/` run by extension:

| Extension | Runs |
|---|---|
| `.sql` | as written |
| `.sql.tmpl` | after Eta renders it ([Templates](/guide/sql-files/templates)) |
| `.txt` | a manifest: files from `db/sql/`, in place |

Other files are not run, though a template still reads the data files beside it. A folder with neither `change/` nor `revert/` is not a change, so shared fragments and archives can sit beside the real ones.


## How are changes and files ordered?


noorm sorts by name at both levels, so the name is the order.

| Level | Pattern | Example |
|---|---|---|
| Change folder | `YYYY-MM-DD-slug` | `2026-10-20-order-status` |
| File | `NNN_slug.ext` | `001_order-status.sql` |

- `change add` builds the folder name from today's date and a slug of your description.
- Pad file numbers to three digits. Names sort as text, so `10_` comes before `9_`.
- `revert/` runs in the same filename order as `change/`. Number its files in the order the undo has to happen.

`invoice_line` references `invoice`, so the change creates the parent first and the revert drops the child first:

```
change/
└── 001_invoice-tables.txt    01_tables/06_invoice.sql, then 01_tables/07_invoice_line.sql
revert/
├── 001_invoice-line.sql      -- DROP TABLE IF EXISTS invoice_line;
└── 002_invoice.sql           -- DROP TABLE IF EXISTS invoice;
```


## How does a change reuse a file from db/sql/?


A `.txt` manifest lists files in `db/sql/`. noorm runs them in place, so each object is defined once and the change never copies its SQL. Use one for anything new (tables, indexes, types, views, functions, seeds) and to rebuild a view, function, procedure, or trigger you edited:

```
# db/changes/2026-10-22-open-orders/change/001_rebuild-views.txt
02_views/01_open_orders.sql
02_views/02_unpaid_invoices.sql
```

A manifest sorts among the other files of its folder. Use that to drop a dependent view, alter the table, then rebuild the view:

```
change/
├── 001_drop-unpaid-invoices.sql  -- DROP VIEW IF EXISTS unpaid_invoices;
├── 002_widen-amount.sql          -- ALTER TABLE invoice_line ALTER COLUMN amount TYPE numeric(14,2);
└── 003_rebuild-views.txt         02_views/02_unpaid_invoices.sql
```

| Rule | Detail |
|---|---|
| Paths | one per line, relative to `paths.sql`: `02_views/01_open_orders.sql`, not `db/sql/02_views/...` |
| Ignored lines | blank lines and lines starting with `#` |
| Order | lines run in file order. A path listed twice in one change runs once, at its first position |
| Content | the file as it is at run time, not as it was when you wrote the change |
| Safe to list | files that can run again: `CREATE TABLE IF NOT EXISTS`, `CREATE OR REPLACE`, seeds with `ON CONFLICT DO NOTHING` |
| Not covered | an edit to a table that already exists. Write the `ALTER` in the change ([Add a column](/guide/changes/add-a-column)) |
| Revert | a manifest in `revert/` rebuilds the current definition. To restore an older one, write its `CREATE OR REPLACE` inline |

A manifest is resolved every time noorm reads the change, so one missing path makes the whole change unreadable:

```mermaid
flowchart TD
    M["001_rebuild-views.txt"] --> E{"every listed path<br/>exists in db/sql/?"}
    E -->|yes| R["runs each file's<br/>current content"]
    E -->|no| U["change is unreadable"]
    U --> L["change list shows<br/>failed with the path"]
    U --> F["ff and next stop here<br/>unless it already ran"]
```

[Forward and revert](/guide/changes/forward-revert#what-happens-when-a-change-folder-cannot-be-read) covers what `ff` does with it. An empty manifest, or one with only comments, is unreadable too.


## What if a listed table changes later?


A manifest runs today's file. Suppose a change creates `invoice` from its file, and you later add a column to that file with an `ALTER` in a second change:

| Database | First change | Second change |
|---|---|---|
| already ran the first | skipped | adds the column |
| ran neither | creates the table with the column | must do nothing |
| built from `db/sql/` | must do nothing | must do nothing |

The guards make the last two rows work: `CREATE TABLE IF NOT EXISTS` in the file, `ADD COLUMN IF NOT EXISTS` in the second change.

SQLite cannot guard `ADD COLUMN`, so there the second change fails on both, and `ff` stops before the changes after it. For existing SQLite databases, avoid it by running `noorm change ff` on each one before you edit a table file that a pending change lists.


## How do I see what is pending?


```bash
noorm change list
```

```
2026-10-19-sales-order (success)
2026-10-20-order-status (reverted)
2026-10-21-invoice (failed): 07_invoice_line.sql: [Err 1] near "(": syntax error
2026-10-23-payment (pending)
1 pending change(s)
```

Each line is `name (status)`. A change recorded in the database whose folder is gone shows `(status, orphaned)`. `--json` adds `appliedAt`, `appliedBy`, `revertedAt`, `errorMessage`, `isNew`, and `orphaned` to each entry. [Forward and revert](/guide/changes/forward-revert#which-statuses-can-a-change-have) defines the five statuses.


## What bites


| Symptom | Cause | Fix |
|---|---|---|
| `change run` fails: files are empty or contain only template placeholders | The scaffolded stub is a comment, and a change needs real SQL | Replace the comment with SQL |
| A folder in `db/changes/` never appears in `change list` | It has neither `change/` nor `revert/` | Add `change/` with at least one file |
| `change list` shows `failed` with `references missing file` | An active change still names a deleted or renamed file under `db/sql/` | Fix the reference if a supported database needs it. Otherwise, [retire the change](/guide/changes/forward-revert#how-do-i-retire-obsolete-changes) |
| You edited an applied change and `change ff` does nothing | `ff` skips applied changes, so databases that ran it keep the old body | Add a new change. `change run <name>` re-executes the edit on the one database you point it at |
| `change ff` fails on a database built from `db/sql/` | A build records no changes, so `ff` replays all of them | Write each statement to be safe to run twice ([Add a column](/guide/changes/add-a-column)) |
| A manifest-listed table file fails on replay: already exists | The file's `CREATE TABLE` has no guard | Write `CREATE TABLE IF NOT EXISTS` in the `db/sql/` file |
| A manifest-listed table file fails on a database that is behind: a referenced table does not exist | The file gained a foreign key to a table that a later change creates | List the newer table's file first in the older manifest. Databases that already ran it skip it |
| `1 pending change(s)` is fewer than `ff` will run | The footer counts `pending` only. `ff` also runs `reverted` and `stale` | Read each status in the list |


## Next


- [Forward and revert](/guide/changes/forward-revert): apply and roll back
- [History](/guide/changes/history): what each run recorded
- [Add a column](/guide/changes/add-a-column): one edit, both folders
- [Templates](/guide/sql-files/templates): `.sql.tmpl` files in changes
