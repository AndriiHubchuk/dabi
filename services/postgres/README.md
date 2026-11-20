# PostgreSQL snapshot imports

A fresh PostgreSQL volume creates the `data` schema, `data.snapshot`, and `data.publish_snapshot(text, jsonb)`. Each destination table is created on its first successful import. Use lowercase ASCII letters, digits, and underscores in table names, starting with a letter or underscore. The name `snapshot` is reserved.

```sql
SELECT * FROM data.publish_snapshot('inventory',
  '[{"sku":"A1","quantity":12,"available":true}]'::jsonb);

SELECT * FROM data.publish_snapshot('shipments',
  '{"columns":{"shipped_on":"date","quantity":"integer"},
    "rows":[{"shipped_on":"2026-01-07","quantity":12}],
    "source_path":"shipments.xlsx","file_version":"sha256:example"}'::jsonb);
```

The function infers columns from the full batch. JSON numbers become `numeric`, strings become `text`, booleans become `boolean`, and nested or mixed values become `jsonb`. Missing cells become SQL NULL. Use `columns` to specify types when needed, including for an empty first import. An empty array clears an existing table while keeping its column types. In n8n, map the parsed input to a JSON array and pass the destination table name and JSON as separate query parameters. Use the `bridge_writer` database role to publish and the `bridge_reader` role for analytics queries.

With the same column names and types, the function replaces every row in the existing table. A changed column map triggers a rebuild. PostgreSQL rejects a rebuild if another database object depends on the table. `data.snapshot` stores the latest source path, file version, revision, row count, and publication time per table. The imported rows live in the destination tables.

## Verification

The bootstrap SQL was tested on a fresh PostgreSQL 19 container. The checks covered independent destinations, an empty typed destination, row replacement, table rebuilds, stale revisions, and rollback after a failed rebuild. The analytics reader could select imported rows and had no UPDATE privilege.
