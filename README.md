# Source Bridge

Source Bridge imports file snapshots into PostgreSQL. n8n downloads files from Nextcloud, parses and validates them, then sends rows to PostgreSQL. Metabase reads the published tables. Each destination has its own snapshot, so multiple files can be imported independently.

## Repository layout

| Path | Purpose |
| --- | --- |
| [compose.yaml](compose.yaml) and [.env.example](.env.example) | Shared service definitions and deployment settings |
| [services/nextcloud/](services/nextcloud/) | Nextcloud image extension that runs background jobs alongside Apache |
| [services/n8n/](services/n8n/) | n8n startup and one-time example workflow import |
| [services/postgres/](services/postgres/) | Database bootstrap SQL and the snapshot import contract |
| [lab/](lab/README.md) | Optional Excel lab with its own Compose overlay, environment template, workflows, fixture generator, and verification record |

## Start the services

Use Docker with Linux containers and Docker Compose v2 or later. From the repository root, copy the environment template if you do not already have an `.env`.

```powershell
Copy-Item .env.example .env
```

Replace the password placeholders with separate random secrets and set a persistent `N8N_ENCRYPTION_KEY`. Keep the key with your backups so n8n can decrypt its saved credentials. Then validate the configuration and start the services.

```powershell
docker compose config --quiet
docker compose up -d --build --wait
docker compose ps
```

| Service | Browser URL by default | Internal address | Persistent state |
| --- | --- | --- | --- |
| Nextcloud | `http://localhost:8080` | `http://nextcloud` | `nextcloud_state` holds the files, settings, and SQLite database. |
| n8n | `http://localhost:5678` | `http://n8n:5678` | `n8n_state` holds the SQLite database, workflows, and credentials. |
| PostgreSQL | Internal only | `postgres:5432` | `postgres_state` holds the analytics database. |
| Metabase | `http://localhost:3000` | `http://metabase:3000` | `metabase_state` holds the local H2 application database. |

The ports bind to loopback. The app state stores suit a local deployment. `docker compose stop` stops the services and preserves their volumes. Start them again with `docker compose up -d --wait`. PostgreSQL runs the bootstrap SQL when initializing a fresh volume.

## Image pins

Image and release sources checked on 2026-11-20.

| Service | Pin | Sources |
| --- | --- | --- |
| Nextcloud | `nextcloud:35.0.3-apache` | [Official image manifest](https://github.com/docker-library/official-images/blob/master/library/nextcloud), [Server release](https://github.com/nextcloud-releases/server/releases/tag/v35.0.3) |
| n8n | `n8nio/n8n:2.48.6` | [Stable release channel](https://docs.n8n.io/changelog), [Published image](https://hub.docker.com/layers/n8nio/n8n/2.48.6/images/sha256-26039962d4f725e590a4bfc81aabc2f22cf9d94b5a8cf47c4da825da14129503) |
| PostgreSQL | `postgres:19.0-trixie` | [19.0 release](https://www.postgresql.org/about/news/postgresql-19-released-3449/), [Official image manifest](https://github.com/docker-library/official-images/blob/master/library/postgres), [Metabase connector version support](https://www.metabase.com/docs/latest/databases/connections/postgresql) |
| Metabase | `metabase/metabase:v0.65.6.2` | [OSS image tags](https://hub.docker.com/r/metabase/metabase/tags), [65.6 release](https://github.com/metabase/metabase/releases/tag/v0.65.6) |

The Nextcloud image runs the bundled five-minute crontab alongside Apache. The n8n image imports the example workflows from `lab/workflows/` before starting the editor. PostgreSQL and Metabase use upstream images directly.

## Configure an import

The first startup adds **Bridge - Shared Import**, **Bridge - Schedule**, and **Bridge - Nextcloud Webhook** as unpublished workflows. Existing workflows with those IDs retain their settings. To import another workbook with the same `Orders` layout and Nextcloud folder, bind credentials in the shared workflow once, then duplicate **Bridge - Schedule** and change `file_name` and `target_table` in **Configure Source**. See the [lab walkthrough](lab/README.md#configure-and-publish-the-n8n-workflows) for credential setup and webhook copies.

1. In Nextcloud, share the source folder with a reader account and create a Nextcloud app password for that account.
2. In n8n, build a workflow with a schedule or an authenticated webhook. Download the chosen file through the reader's WebDAV path, then parse and validate its rows.
3. Add an **Execute Query** node with PostgreSQL credentials for `bridge_writer`. Use `postgres:5432`, the database in `ANALYTICS_DB`, and `ANALYTICS_WRITER_PASSWORD`. Set the query to `SELECT * FROM data.publish_snapshot($1::text, $2::jsonb)` and bind the destination table name and JSON separately.
4. In Metabase, add PostgreSQL as a data source with the `bridge_reader` role and `ANALYTICS_READER_PASSWORD`. Include the `data` schema when selecting schemas to sync.

See the [PostgreSQL import contract](services/postgres/README.md) for JSON formats, type inference, and replacement behavior. For a complete Excel walkthrough, use the [lab](lab/README.md).
