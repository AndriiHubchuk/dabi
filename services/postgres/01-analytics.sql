\set ON_ERROR_STOP on
\getenv writer_user ANALYTICS_WRITER_USER
\getenv writer_password ANALYTICS_WRITER_PASSWORD
\getenv reader_user ANALYTICS_READER_USER
\getenv reader_password ANALYTICS_READER_PASSWORD

BEGIN;

CREATE ROLE :"writer_user" LOGIN PASSWORD :'writer_password';
CREATE ROLE :"reader_user" LOGIN PASSWORD :'reader_password';
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"DBNAME" TO :"writer_user", :"reader_user";
CREATE SCHEMA data;

-- The bootstrap role owns the SECURITY DEFINER function and creates imported
-- tables. Grant the configured reader access to its future tables in data.
ALTER DEFAULT PRIVILEGES IN SCHEMA data GRANT SELECT ON TABLES TO :"reader_user";

CREATE TABLE data.snapshot (
    table_name text PRIMARY KEY,
    revision bigint NOT NULL DEFAULT 0,
    source_path text,
    file_version text,
    trigger_name text,
    row_count integer NOT NULL DEFAULT 0 CHECK (row_count >= 0),
    published_at timestamptz
);

CREATE FUNCTION data.publish_snapshot(target_table text, payload jsonb)
RETURNS TABLE (trigger_name text, file_version text, status text, row_count integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO pg_catalog
AS $$
DECLARE
    current_snapshot data.snapshot%ROWTYPE;
    incoming_rows jsonb;
    requested_types jsonb;
    existing_types jsonb;
    incoming_types jsonb;
    column_definitions text;
    target_kind "char";
    imported_count integer;
BEGIN
    -- The writer can publish tables only in data. Reserve the metadata table
    -- and reject identifiers that PostgreSQL would truncate or reinterpret.
    IF target_table IS NULL OR target_table !~ '^[a-z_][a-z0-9_]{0,62}$'
       OR target_table = 'snapshot' THEN
        RAISE EXCEPTION 'Invalid target table name: %', target_table;
    END IF;

    -- Accept a plain array for ad hoc imports, or an envelope with rows,
    -- optional column types, and the provenance supplied by n8n.
    incoming_rows := CASE jsonb_typeof(payload)
        WHEN 'array' THEN payload
        WHEN 'object' THEN payload->'rows'
    END;
    requested_types := CASE WHEN jsonb_typeof(payload) = 'object' THEN payload->'columns' END;
    IF jsonb_typeof(incoming_rows) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Expected an array of row objects or an object with a rows array';
    END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(incoming_rows) AS r(row_data)
               WHERE jsonb_typeof(r.row_data) <> 'object') THEN
        RAISE EXCEPTION 'Each row must be a JSON object';
    END IF;
    IF requested_types IS NOT NULL AND jsonb_typeof(requested_types) <> 'object' THEN
        RAISE EXCEPTION 'columns must be an object mapping column names to PostgreSQL types';
    END IF;

    -- Create the lock row even for a new destination. Concurrent calls for
    -- the same destination wait here before reading its structure or writing.
    INSERT INTO data.snapshot (table_name) VALUES (target_table) ON CONFLICT DO NOTHING;
    SELECT s.* INTO STRICT current_snapshot
    FROM data.snapshot AS s WHERE s.table_name = target_table FOR UPDATE;

    -- The file version is meaningful together with its source path. An
    -- optional revision lets n8n reject data downloaded before a newer publish.
    IF current_snapshot.source_path = payload->>'source_path'
       AND current_snapshot.file_version = payload->>'file_version' THEN
        RETURN QUERY SELECT payload->>'trigger_name', payload->>'file_version',
                            'unchanged'::text, current_snapshot.row_count;
        RETURN;
    END IF;
    IF payload->>'revision' IS NOT NULL
       AND current_snapshot.revision <> (payload->>'revision')::bigint THEN
        RETURN QUERY SELECT payload->>'trigger_name', payload->>'file_version',
                            'stale'::text, current_snapshot.row_count;
        RETURN;
    END IF;

    -- Read actual column types from the catalog. Compare maps by name and type
    -- so changing the order of keys in a JSON object never triggers a rebuild.
    SELECT c.relkind, coalesce(
        jsonb_object_agg(a.attname, format_type(a.atttypid, a.atttypmod))
            FILTER (WHERE a.attname IS NOT NULL), '{}'::jsonb
    )
    INTO target_kind, existing_types
    FROM pg_class AS c
    LEFT JOIN pg_attribute AS a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    WHERE c.relnamespace = 'data'::regnamespace AND c.relname = target_table
    GROUP BY c.relkind;

    IF target_kind IS NOT NULL AND target_kind <> 'r' THEN
        RAISE EXCEPTION 'Destination % must be an ordinary table', target_table;
    END IF;

    -- Infer columns across the entire batch, including keys missing from
    -- some rows. Preserve structured or mixed values as JSONB. Infer null-only
    -- columns from the existing type, or use text on the first import.
    WITH fields AS (
        SELECT f.key, jsonb_typeof(f.value) AS kind
        FROM jsonb_array_elements(incoming_rows) AS r(row_data)
        CROSS JOIN LATERAL jsonb_each(r.row_data) AS f
    ), kinds AS (
        SELECT key, count(DISTINCT kind) FILTER (WHERE kind <> 'null') AS kind_count,
               min(kind) FILTER (WHERE kind <> 'null') AS kind
        FROM fields GROUP BY key
    )
    SELECT coalesce(jsonb_object_agg(key, CASE
        WHEN kind_count = 0 THEN coalesce(existing_types->>key, 'text')
        WHEN kind_count > 1 THEN 'jsonb'
        WHEN kind = 'number' THEN 'numeric'
        WHEN kind = 'boolean' THEN 'boolean'
        WHEN kind = 'string' THEN 'text'
        ELSE 'jsonb'
    END), '{}'::jsonb) INTO incoming_types
    FROM kinds;

    -- Explicit types override inference. A header-only import can declare its
    -- structure, while an empty bare array keeps the existing table structure.
    IF requested_types IS NOT NULL THEN
        incoming_types := incoming_types || requested_types;
    ELSIF incoming_rows = '[]'::jsonb THEN
        incoming_types := coalesce(existing_types, '{}'::jsonb);
    END IF;
    IF incoming_types = '{}'::jsonb THEN
        RAISE EXCEPTION 'No columns found; provide rows with keys or declare columns';
    END IF;

    -- Quote identifiers and allow only known SQL type names. Pass row data as
    -- a bound parameter below, so cell values can never become SQL syntax.
    IF EXISTS (
        SELECT FROM jsonb_each_text(incoming_types) AS t
        WHERE t.key = '' OR octet_length(t.key) > 63
           OR t.value IS NULL
           OR t.value NOT IN (
               'text', 'boolean', 'integer', 'bigint', 'numeric', 'date', 'jsonb',
               'timestamp without time zone'
           )
    ) THEN
        RAISE EXCEPTION 'Invalid column name or unsupported column type';
    END IF;
    SELECT string_agg(format('%I %s', t.key, t.value), ', ' ORDER BY t.key)
    INTO column_definitions FROM jsonb_each_text(incoming_types) AS t;

    -- A matching table keeps its identity and grants. For a schema change,
    -- DROP uses RESTRICT by default so dependent objects are protected.
    -- The DDL, row replacement, and metadata update are one transaction.
    IF target_kind IS NULL OR existing_types IS DISTINCT FROM incoming_types THEN
        IF target_kind IS NOT NULL THEN
            EXECUTE format('DROP TABLE data.%I', target_table);
        END IF;
        EXECUTE format('CREATE TABLE data.%I (%s)', target_table, column_definitions);
    ELSE
        EXECUTE format('DELETE FROM data.%I', target_table);
    END IF;

    -- Use the same column order for the destination and JSON conversion.
    EXECUTE format(
        'INSERT INTO data.%I (%s) SELECT * FROM jsonb_to_recordset($1) AS r(%s)',
        target_table,
        (SELECT string_agg(format('%I', key), ', ' ORDER BY key) FROM jsonb_object_keys(incoming_types) AS key),
        column_definitions
    ) USING incoming_rows;
    GET DIAGNOSTICS imported_count = ROW_COUNT;

    -- Publish provenance only after all rows have been written successfully.
    UPDATE data.snapshot AS s
    SET revision = s.revision + 1,
        source_path = payload->>'source_path',
        file_version = payload->>'file_version',
        trigger_name = payload->>'trigger_name',
        row_count = imported_count,
        published_at = clock_timestamp()
    WHERE s.table_name = target_table;

    RETURN QUERY SELECT payload->>'trigger_name', payload->>'file_version',
                        'published'::text, imported_count;
END;
$$;

REVOKE ALL ON FUNCTION data.publish_snapshot(text, jsonb) FROM PUBLIC;
GRANT USAGE ON SCHEMA data TO :"writer_user", :"reader_user";
GRANT SELECT ON data.snapshot TO :"writer_user", :"reader_user";
GRANT EXECUTE ON FUNCTION data.publish_snapshot(text, jsonb) TO :"writer_user";

COMMIT;
