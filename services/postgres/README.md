# PostgreSQL snapshot imports

A fresh PostgreSQL volume runs [the bootstrap SQL](01-analytics.sql) and creates the `data` schema, `data.snapshot`, and `data.publish_snapshot(text, jsonb)`. Each destination table is created on its first successful import. Use up to 63 lowercase ASCII letters, digits, and underscores in table names, starting with a letter or underscore. The name `snapshot` is reserved.

```sql
SELECT * FROM data.publish_snapshot('inventory',
  '[{"sku":"A1","quantity":12,"available":true}]'::jsonb);

SELECT * FROM data.publish_snapshot('shipments',
  '{"columns":{"shipped_on":"date","quantity":"integer"},
    "rows":[{"shipped_on":"2026-01-07","quantity":12}],
    "source_path":"shipments.xlsx","file_version":"version-1"}'::jsonb);
```

The function accepts an array of JSON objects or an object with a `rows` array. It infers columns across the full batch. JSON numbers become `numeric`, strings become `text`, booleans become `boolean`, and nested or mixed values become `jsonb`. Missing cells become SQL NULL. For a column containing only nulls, it reuses the existing type if present, or uses `text` on the first import.

Use the optional `columns` object to override inferred types or declare columns for an empty first import. Supported types are `text`, `boolean`, `integer`, `bigint`, `numeric`, `date`, `timestamp without time zone`, and `jsonb`. A plain empty array clears an existing table and keeps its column types.

With the same column names and types, the function replaces every row in the existing table. A changed column map triggers a rebuild. PostgreSQL rejects a rebuild if another database object depends on the table. The new rows and snapshot metadata are committed together. An error rolls back the replacement.

An envelope can include `source_path`, `file_version`, `trigger_name`, and `revision`. The function returns `published` after writing rows, `unchanged` when the source path and file version already match, and `stale` when the supplied revision differs from the current revision. Read revision `0` for a destination without a snapshot. The result includes the trigger, file version, and row count. `data.snapshot` stores the latest publication metadata per destination table.

The role in `ANALYTICS_WRITER_USER` can read snapshot metadata and call the function. The role in `ANALYTICS_READER_USER` can read the metadata and imported tables, including newly created or rebuilt tables.

## Update an existing database

An initialized volume keeps the installed function when the container restarts. To add timestamp support, replace only the function definition as the PostgreSQL bootstrap user. The command below preserves tables, snapshots, and role grants. Run it from the repository root for the main stack.

```powershell
$sql = Get-Content -Raw services/postgres/01-analytics.sql
$definition = [regex]::Match($sql, '(?ms)^CREATE FUNCTION data\.publish_snapshot\b.*?^\$\$;')
if (!$definition.Success) { throw 'Snapshot function definition not found.' }
$admin = Read-Host 'ANALYTICS_ADMIN_USER'
$database = Read-Host 'ANALYTICS_DB'
($definition.Value -replace '^CREATE FUNCTION', 'CREATE OR REPLACE FUNCTION') |
    docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U $admin -d $database
```

For the lab, use `../services/postgres/01-analytics.sql` from `lab/` and replace `docker compose` with `Invoke-LabCompose`. Use the usernames and database from the environment file that initialized that stack.

## Verification

The bootstrap SQL was tested on fresh PostgreSQL 19 containers. Checks covered independent destinations, an empty typed destination, row replacement, table rebuilds, stale revisions, and rollback after a failed rebuild. A separate run used custom names for all three roles and verified that the reader could select rebuilt tables and had neither UPDATE nor function execution privileges.
