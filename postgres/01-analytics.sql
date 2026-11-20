\set ON_ERROR_STOP on
\getenv writer_password ANALYTICS_WRITER_PASSWORD
\getenv reader_password ANALYTICS_READER_PASSWORD

BEGIN;

CREATE ROLE bridge_writer LOGIN PASSWORD :'writer_password';
CREATE ROLE bridge_reader LOGIN PASSWORD :'reader_password';
REVOKE ALL ON DATABASE :"DBNAME" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"DBNAME" TO bridge_writer, bridge_reader;
CREATE SCHEMA analytics;

CREATE TABLE analytics.orders (
    order_id integer PRIMARY KEY CHECK (order_id > 0),
    customer_name text NOT NULL CHECK (btrim(customer_name) <> ''),
    order_date date NOT NULL,
    amount numeric(12, 2) NOT NULL
);

CREATE TABLE analytics.snapshot (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    revision bigint NOT NULL DEFAULT 0,
    source_path text,
    file_version text,
    trigger_name text,
    row_count integer NOT NULL DEFAULT 0 CHECK (row_count >= 0),
    published_at timestamptz
);

INSERT INTO analytics.snapshot DEFAULT VALUES;

CREATE FUNCTION analytics.publish_snapshot(payload jsonb)
RETURNS TABLE (trigger_name text, file_version text, status text, row_count integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO pg_catalog
AS $$
DECLARE
    current_snapshot analytics.snapshot%ROWTYPE;
    imported_count integer;
BEGIN
    -- Serialize publishers and check the revision observed before the download.
    SELECT s.* INTO STRICT current_snapshot
    FROM analytics.snapshot AS s WHERE s.singleton FOR UPDATE;

    IF current_snapshot.source_path = payload->>'source_path'
       AND current_snapshot.file_version = payload->>'file_version' THEN
        RETURN QUERY SELECT payload->>'trigger_name', payload->>'file_version',
                            'unchanged'::text, current_snapshot.row_count;
        RETURN;
    END IF;

    IF current_snapshot.revision <> (payload->>'revision')::bigint THEN
        RETURN QUERY SELECT payload->>'trigger_name', payload->>'file_version',
                            'stale'::text, current_snapshot.row_count;
        RETURN;
    END IF;

    DELETE FROM analytics.orders;
    INSERT INTO analytics.orders (order_id, customer_name, order_date, amount)
    SELECT r.order_id, r.customer_name, r.order_date, r.amount
    FROM jsonb_to_recordset(payload->'rows') AS r(
        order_id integer, customer_name text, order_date date, amount numeric
    );
    GET DIAGNOSTICS imported_count = ROW_COUNT;

    UPDATE analytics.snapshot AS s
    SET revision = s.revision + 1,
        source_path = payload->>'source_path',
        file_version = payload->>'file_version',
        trigger_name = payload->>'trigger_name',
        row_count = imported_count,
        published_at = clock_timestamp()
    WHERE s.singleton;

    RETURN QUERY SELECT payload->>'trigger_name', payload->>'file_version',
                        'published'::text, imported_count;
END;
$$;

REVOKE ALL ON FUNCTION analytics.publish_snapshot(jsonb) FROM PUBLIC;
GRANT USAGE ON SCHEMA analytics TO bridge_writer, bridge_reader;
GRANT SELECT ON analytics.snapshot TO bridge_writer;
GRANT EXECUTE ON FUNCTION analytics.publish_snapshot(jsonb) TO bridge_writer;
GRANT SELECT ON analytics.orders, analytics.snapshot TO bridge_reader;

COMMIT;
