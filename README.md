# Data Bridge

Short name: `dabi`.

Collect data from sources supported by n8n and publish it to PostgreSQL for analysis in Metabase. Each destination has its own snapshot, so sources can be imported independently.

## Repository layout

| Path | Purpose |
| --- | --- |
| [compose.yaml](compose.yaml) and [.env.example](.env.example) | Shared service definitions and deployment settings |
| [services/n8n/](services/n8n/) | n8n startup and one-time example workflow import |
| [services/postgres/](services/postgres/) | Database bootstrap SQL and the snapshot import contract |
| [services/n8n/workflows/](services/n8n/workflows/) | Shared n8n workflows for scheduled and webhook imports |
| [lab/](lab/README.md) | Nextcloud lab, fixtures, and setup guide |

The lab uses separate host ports and can run alongside the main deployment. After configuring `lab/.env`, run `powershell -NoProfile -ExecutionPolicy Bypass -File ./lab/compose.ps1` from the repository root. See the [lab setup](lab/README.md#start-and-stop) for details.

## Start the services

All services use published images; no image build is required. Compose mounts the n8n startup scripts and workflows read-only from `services/n8n/`, so keep those files available when starting the stack. PostgreSQL uses `postgres:17-bookworm`.

Use Docker with Linux containers and Docker Compose v2 or later. From the repository root, copy the environment template if you do not already have an `.env`.

```powershell
if (!(Test-Path -LiteralPath .env)) { Copy-Item .env.example .env }
```

Replace the password placeholders with separate random secrets and set a persistent `N8N_ENCRYPTION_KEY`. Keep the key with your backups so n8n can decrypt its saved credentials.

| PostgreSQL role | Username setting | Password setting |
| --- | --- | --- |
| Database bootstrap and object owner | `ANALYTICS_ADMIN_USER` | `ANALYTICS_ADMIN_PASSWORD` |
| n8n snapshot publisher | `ANALYTICS_WRITER_USER` | `ANALYTICS_WRITER_PASSWORD` |
| Metabase read-only connection | `ANALYTICS_READER_USER` | `ANALYTICS_READER_PASSWORD` |

Use three distinct usernames. PostgreSQL provisions these roles and `ANALYTICS_DB` on a fresh volume. For an initialized database, coordinate any changes to role names or passwords with the database configuration and the saved application credentials.

```powershell
docker compose config --quiet
docker compose up -d --wait
docker compose ps
```

| Service | Browser URL by default | Internal address | Persistent state |
| --- | --- | --- | --- |
| n8n | `http://localhost:5678` | `http://n8n:5678` | `n8n_state` holds the SQLite database, workflows, and credentials. |
| PostgreSQL 17 | Internal only | `postgres:5432` | `postgres_state` stores the database at `/var/lib/postgresql/data`. |
| Metabase | `http://localhost:3000` | `http://metabase:3000` | `metabase_state` holds the local H2 application database. |

Ports bind to loopback. `docker compose stop` stops services; `docker compose up -d --wait` resumes them. `docker compose down` removes containers and the network but keeps volumes. Adding `--volumes` deletes persistent data.

## Configure an import

The first startup adds three unpublished examples that import CSV or XLSX from Nextcloud. The [lab Compose configuration](lab/README.md) starts the Nextcloud service that these examples use.

The templates take connection and source configuration as inputs, including `nextcloud_url`, the WebDAV path, and destination table. See the [workflow input contract](services/n8n/workflows/README.md) for direct calls and trigger adapter configuration. No lab account or file is preconfigured.

1. In n8n, build a workflow with a schedule or an authenticated webhook. Retrieve data using the credentials and nodes required by your source, then parse and validate the rows.
2. Add a **Postgres → Execute Query** node with credentials from `ANALYTICS_WRITER_USER` and `ANALYTICS_WRITER_PASSWORD`. Use host `postgres`, port `5432`, and the database in `ANALYTICS_DB`. Set the query to `SELECT * FROM data.publish_snapshot($1::text, $2::jsonb)`. For an input item with `target_table` and a parsed `rows` array, set **Query Parameters** to `={{ [$json.target_table, JSON.stringify($json.rows)] }}`.
3. In Metabase, add PostgreSQL with host `postgres`, port `5432`, database from `ANALYTICS_DB`, and credentials from `ANALYTICS_READER_USER` and `ANALYTICS_READER_PASSWORD`. Disable SSL for the internal connection and include the `data` schema when selecting schemas to sync.

See the [PostgreSQL import contract](services/postgres/README.md) for JSON formats, type inference, and replacement behavior. For a complete Excel walkthrough, use the [lab](lab/README.md).
