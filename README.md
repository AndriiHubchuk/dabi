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
| [lab/](lab/README.md) | Optional Excel lab with its own Compose overlay, environment template, fixture generator, and verification record |

## Start the services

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
docker compose up -d --build --wait
docker compose ps
```

| Service | Browser URL by default | Internal address | Persistent state |
| --- | --- | --- | --- |
| n8n | `http://localhost:5678` | `http://n8n:5678` | `n8n_state` holds the SQLite database, workflows, and credentials. |
| PostgreSQL | Internal only | `postgres:5432` | `postgres_state` holds the analytics database. |
| Metabase | `http://localhost:3000` | `http://metabase:3000` | `metabase_state` holds the local H2 application database. |

The ports bind to loopback. The app state stores suit a local deployment. `docker compose stop` stops the services and preserves their volumes. Start them again with `docker compose up -d --wait`. Use `docker compose down` to remove containers and the network while preserving named volumes. Adding `--volumes` deletes the selected Compose project's persistent data.

## Existing deployments

The default Compose project name is now `dabi` (`dabi-lab` for the lab). Compose uses this name to select containers and named volumes. To keep an existing deployment's state, set `COMPOSE_PROJECT_NAME` to its previous value in `.env` before starting it with the updated files. Renaming the project does not migrate existing volumes.

Existing workflow IDs, account names, and the previous import marker remain compatible. Seeded workflows retain their saved names and settings. The lab now uses **Import Lab**, **WebDAV import**, the webhook path `sales`, and the header `X-Webhook-Token`. For an existing lab, either keep its saved folder paths, webhook path, and header consistently in workflows and helper-script configuration, or update the workflows, shared folder, credential, and registered listeners together. The webhook helper accepts `-OwnerPath` and `-WebhookPath`; change its header key if retaining the previous header.

## Image pins

Image and release sources checked on 2026-11-20.

| Service | Pin | Sources |
| --- | --- | --- |
| n8n | `n8nio/n8n:2.48.6` | [Stable release channel](https://docs.n8n.io/changelog), [Published image](https://hub.docker.com/layers/n8nio/n8n/2.48.6/images/sha256-26039962d4f725e590a4bfc81aabc2f22cf9d94b5a8cf47c4da825da14129503) |
| PostgreSQL | `postgres:19.0-trixie` | [19.0 release](https://www.postgresql.org/about/news/postgresql-19-released-3449/), [Official image manifest](https://github.com/docker-library/official-images/blob/master/library/postgres), [Metabase connector version support](https://www.metabase.com/docs/latest/databases/connections/postgresql) |
| Metabase | `metabase/metabase:v0.65.6.2` | [OSS image tags](https://hub.docker.com/r/metabase/metabase/tags), [65.6 release](https://github.com/metabase/metabase/releases/tag/v0.65.6) |

The n8n image imports the example workflows from `services/n8n/workflows/` on the first startup of each n8n state volume. PostgreSQL and Metabase use upstream images directly.

## Configure an import

The first startup adds three unpublished examples that import CSV or XLSX from Nextcloud. Existing workflows with those IDs retain their settings. The [lab Compose configuration](lab/README.md) starts the Nextcloud service that these examples use.

The templates take connection and source configuration as inputs, including `nextcloud_url`, the WebDAV path, and destination table. See the [workflow input contract](services/n8n/workflows/README.md) for direct calls and trigger adapter configuration. No lab account or file is preconfigured.

1. In n8n, build a workflow with a schedule or an authenticated webhook. Retrieve data using the credentials and nodes required by your source, then parse and validate the rows.
2. Add a **Postgres → Execute Query** node with credentials from `ANALYTICS_WRITER_USER` and `ANALYTICS_WRITER_PASSWORD`. Use host `postgres`, port `5432`, and the database in `ANALYTICS_DB`. Set the query to `SELECT * FROM data.publish_snapshot($1::text, $2::jsonb)`. For an input item with `target_table` and a parsed `rows` array, set **Query Parameters** to `={{ [$json.target_table, JSON.stringify($json.rows)] }}`.
3. In Metabase, add PostgreSQL as a data source with `ANALYTICS_READER_USER` and `ANALYTICS_READER_PASSWORD`. Include the `data` schema when selecting schemas to sync.

See the [PostgreSQL import contract](services/postgres/README.md) for JSON formats, type inference, and replacement behavior. For a complete Excel walkthrough, use the [lab](lab/README.md).
