# Source Bridge integration lab

Nextcloud stores an Excel workbook. n8n imports its `Orders` sheet as a complete snapshot into PostgreSQL. Metabase reads the published orders.

## Prerequisites and image pins

Use Docker with Linux containers, Docker Compose v2 or later, a browser, and PowerShell (Windows PowerShell 5.1 or PowerShell 7). Run commands from the repository root. With PowerShell 7, use `pwsh` to launch the scripts.

Image and release sources checked on 2026-11-20.

| Service | Pin | Sources |
| --- | --- | --- |
| Nextcloud | `nextcloud:35.0.3-apache` | [Official image manifest](https://github.com/docker-library/official-images/blob/master/library/nextcloud), [Server release](https://github.com/nextcloud-releases/server/releases/tag/v35.0.3) |
| n8n | `n8nio/n8n:2.48.6` | [Stable release channel](https://docs.n8n.io/changelog), [Published image](https://hub.docker.com/layers/n8nio/n8n/2.48.6/images/sha256-26039962d4f725e590a4bfc81aabc2f22cf9d94b5a8cf47c4da825da14129503) |
| PostgreSQL | `postgres:19.0-trixie` | [19.0 release](https://www.postgresql.org/about/news/postgresql-19-released-3449/), [Official image manifest](https://github.com/docker-library/official-images/blob/master/library/postgres), [Metabase connector version support](https://www.metabase.com/docs/latest/databases/connections/postgresql) |
| Metabase | `metabase/metabase:v0.65.6.2` | [OSS image tags](https://hub.docker.com/r/metabase/metabase/tags), [65.6 release](https://github.com/metabase/metabase/releases/tag/v0.65.6) |

The Nextcloud Dockerfile adds an entrypoint wrapper that runs the official image's bundled five-minute crontab alongside Apache, then hands off to the official entrypoint. The other services use upstream images directly.

## Start and stop

```powershell
Copy-Item .env.example .env
# Print a new random 32-byte hex value. Repeat independently for each secret.
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$bytes = New-Object byte[] 32
$rng.GetBytes($bytes)
[BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
$rng.Dispose()
# Edit .env and replace every placeholder before starting.
docker compose --env-file .env.example config --quiet
docker compose up -d
docker compose ps
```

Store the n8n encryption key with your local backups and retain it across restarts. Generate a separate value for the webhook header secret and enter it when prompted during credential setup and listener registration. Keep local credentials and any secret-bearing exports in ignored files. PostgreSQL initialization runs only on a fresh volume. Subsequent role password changes require changing the roles in PostgreSQL and updating the corresponding credentials in n8n and Metabase.

To start with fresh volumes when an earlier lab stack already exists, set `COMPOSE_PROJECT_NAME=source-bridge-local` in `.env` before starting. Choose a project name that you have not used before.

| Service | Browser URL | Internal URL | Named volume and application state |
| --- | --- | --- | --- |
| Nextcloud | `http://localhost:8080` | `http://nextcloud:80` | `nextcloud_state` contains SQLite, configuration, and files under `/var/www/html` |
| n8n | `http://localhost:5678` | `http://n8n:5678` | `n8n_state` contains SQLite, encrypted credentials, workflows, execution history, and retry state under `/home/node/.n8n` |
| Metabase | `http://localhost:3000` | `http://metabase:3000` | `metabase_state` contains the embedded H2 app store with saved questions and data source configuration under `/metabase-data` |
| PostgreSQL | Internal only | `postgres:5432` | `postgres_state` contains the analytics cluster under `/var/lib/postgresql` |

Loopback ports can be changed in `.env`. H2 and SQLite are used for this local lab. Use `docker compose stop` and `docker compose up -d` to stop and resume. `docker compose down` removes the containers and network and preserves the named volumes. **Destructive reset:** `docker compose down --volumes` deletes all application and analytics state.

## Prepare Nextcloud and the fixtures

1. Sign in to Nextcloud with `NEXTCLOUD_ADMIN_USER` and `NEXTCLOUD_ADMIN_PASSWORD` from `.env`. From the account menu, open **Accounts** and create two ordinary users, `bridge_owner` and `bridge_reader`.
2. Sign in as `bridge_owner`. In **Files**, create a folder called `Bridge Lab`, share it with `bridge_reader`, and set its permissions to view only. Disable editing, creating, deleting, and resharing if shown separately.
3. Sign in as `bridge_reader` in a separate browser profile, accept the share if prompted, and confirm that **Files** shows `Bridge Lab`. Under **Personal settings → Security → Devices & sessions**, create an app password named **Source Bridge WebDAV**. Use that password for the Basic Auth credential in n8n.
4. Generate the fixtures and upload `fixtures/v1/sales.xlsx` through the owner's Files UI into `Bridge Lab`. Each fixture has the same upload filename. Use the overwrite option for later versions.

If Nextcloud reports **Error while creating device token**, sign in again as `bridge_reader` in a private browser window. Use the reader's current Nextcloud login password if prompted to confirm. If the web form still fails, use Nextcloud's interactive CLI and copy the generated app password into n8n. [Nextcloud account and token commands](https://docs.nextcloud.com/server/stable/admin_manual/occ_users.html)

```powershell
docker compose exec --user www-data nextcloud php occ user:auth-tokens:add --name="Source Bridge WebDAV" bridge_reader
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-Fixtures.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Test-WebDav.ps1
```

The WebDAV check runs inside the n8n container. It expects `PROPFIND 207` with the workbook listed, `GET 200` with an ETag or byte hash, and `PUT 403` when the reader tries to upload the same bytes to the existing workbook.

Each trigger has a **Configure Source** node. Set `source_path` to the reader's WebDAV path, with URL-encoded path segments, for example `/remote.php/dav/files/bridge_reader/Bridge%20Lab/sales.xlsx`. The webhook also needs `event_path`, the owner's literal file path, for example `/bridge_owner/files/Bridge Lab/sales.xlsx`. Use the same owner path in the Nextcloud listener registration (`-OwnerPath`). To test a custom reader path, pass `-Reader` and `-DavPath` to `Test-WebDav.ps1`. Edit and republish the workflow to change files. [Nextcloud WebDAV operations](https://docs.nextcloud.com/server/stable/developer_manual/client_apis/WebDAV/basic.html)

Set `target_table` in **Configure Source**. The sample workflows default to `orders`. Assign a different target table to each independent file. Triggers with the same target table replace the same snapshot.

## Import and publish the n8n workflows

1. Open n8n and create the initial n8n owner account. Then import the three committed workflows with `docker compose exec n8n n8n import:workflow --separate --input=/workflows`. Refresh the editor. Use the CLI import on the initial installation because the exports contain stable workflow IDs.
2. Open **Bridge - Shared Import**. In **Download Workbook**, create a **Basic Auth** credential with username `bridge_reader` and its Nextcloud app password. In **Read Published Revision**, create a **Postgres** credential with host `postgres`, port `5432`, database `ANALYTICS_DB` (default `analytics`), user `bridge_writer`, and password `ANALYTICS_WRITER_PASSWORD`. Use SSL **Disable** for the internal lab. Select the same credential in **Publish Snapshot**.
3. Save and publish **Bridge - Shared Import** before publishing either trigger. In each trigger workflow's **Run Shared Import** node, confirm it selects **Bridge - Shared Import**, maps `trigger_name`, `source_path`, and `target_table`, and waits for completion. Reselect the sub-workflow if the editor requires it.
4. Publish **Bridge - Schedule**. The default interval is one minute. Change the interval in **Every Minute** and republish to apply it. `WORKFLOW_TIMEZONE` sets the instance default timezone.
5. Open **Executions**, wait for a successful scheduled run, and inspect **Run Shared Import**. It returns `trigger_name`, `file_version`, `status`, and `row_count`. Expect `published` with two rows, then `unchanged` with two rows on the next execution. Failed executions show the failing node and retain the results of completed stages. With a failed download, no downloaded file version exists.

The HTTP request fetches the configured file with the reader credential. The import uses the ETag from that same GET, with a SHA-256 fallback. The **Orders** sheet must have exactly one of each required header. IDs are positive PostgreSQL integers and unique. Names must be nonempty text. For the demo, use ISO dates stored as Excel text (`YYYY-MM-DD`), and numeric amounts with up to two decimal places and ten integer digits. A valid header-only sheet represents an empty snapshot.

For an existing installation, unpublish the old triggers and import the updated JSON into new drafts in the editor. Reuse your existing credentials, select the updated shared import in both caller nodes, and publish the shared import before publishing the triggers. Keep the existing webhook URL and listener registrations if the owner path stays the same. Run `docker compose up -d` after switching the workflows to apply the updated container configuration.

n8n queues production executions one at a time and each parent waits for its shared import to finish. PostgreSQL locks the snapshot row for the target table, checks the revision read before downloading, and replaces the rows and provenance in one transaction. A manual execution that loses a revision race returns `stale`. Start a fresh execution to read the current file again. A failed download, validation, or SQL transaction leaves the previous snapshot queryable. [n8n concurrency control](https://docs.n8n.io/hosting/scaling/concurrency-control/)

## Import other datasets

A fresh PostgreSQL volume creates the `data` schema, `data.snapshot`, and `data.publish_snapshot(text, jsonb)`. Each destination table is created on its first successful import. Use lowercase ASCII letters, digits, and underscores in table names, starting with a letter or underscore. The name `snapshot` is reserved.

```sql
SELECT * FROM data.publish_snapshot('inventory',
  '[{"sku":"A1","quantity":12,"available":true}]'::jsonb);

SELECT * FROM data.publish_snapshot('shipments',
  '{"columns":{"shipped_on":"date","quantity":"integer"},
    "rows":[{"shipped_on":"2026-01-07","quantity":12}],
    "source_path":"shipments.xlsx","file_version":"sha256:example"}'::jsonb);
```

The function infers columns from the full batch. JSON numbers become `numeric`, strings become `text`, booleans become `boolean`, and nested or mixed values become `jsonb`. Missing cells become SQL NULL. Use `columns` to specify types when needed, including for an empty first import. An empty array clears an existing table while keeping its column types. The sample n8n workflow still validates the `Orders` layout. For other layouts, map your parsed rows to a JSON array and pass the table name and JSON as separate query parameters.

With the same column names and types, the function replaces every row in the existing table. A changed column map triggers a rebuild. PostgreSQL rejects a rebuild if another database object depends on the table. `data.snapshot` stores the latest source path, file version, revision, row count, and publication time per table. The imported rows live in the destination tables.

## Register and test the Nextcloud webhook

1. Unpublish **Bridge - Schedule** to isolate the test. Open **Bridge - Nextcloud Webhook**, create a **Header Auth** credential in **Authenticated Nextcloud Event**, set its name to `X-Source-Bridge-Token`, and paste the generated secret as the value. Save and publish the workflow.
2. Enable the Nextcloud app, choose Cron background jobs, and allow the lab's Nextcloud container to call the private n8n endpoint.

```powershell
docker compose exec --user www-data nextcloud php occ app:enable webhook_listeners
docker compose exec --user www-data nextcloud php occ background:cron
docker compose exec --user www-data nextcloud php occ config:system:set allow_local_remote_servers --type=boolean --value=true
```

3. As the Nextcloud administrator, create a separate app password under **Personal settings → Security → Devices & sessions**. Run the registration command once. It posts the three listeners through the OCS API and prompts for the admin app password and the webhook header secret. For customized values, pass `-AdminUser`, `-NextcloudUrl`, or `-OwnerPath` as appropriate.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-NextcloudWebhook.ps1 -Action Register
docker compose exec --user www-data nextcloud php occ webhook_listeners:list
```

Nextcloud sends JSON POST requests to `http://n8n:5678/webhook/source-bridge-sales`. The registration sets `Content-Type: application/json` so n8n parses the event body. Listeners match the exact owner path. The n8n receiver checks the header credential, event class, and path, then uses the configured reader WebDAV path. Allow up to about five minutes for the cron pass. For an immediate pass after an upload, run the lab's cron job manually.

```powershell
docker compose exec --user www-data nextcloud php -f cron.php
```

4. Test the receiver independently before overwriting the file. The accepted synthetic event should return HTTP 200 and create an `unchanged` execution. With `-IgnoreFile`, the request should reach the receiver and stop at **Configured File Event?**. A missing or wrong header should return an authentication error.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-NextcloudWebhook.ps1 -Action Synthetic
```

5. Verify real delivery with the schedule still unpublished. To inspect first-upload events, use a fresh target or temporarily move the existing file out of the folder, then upload v1 as owner with the listeners active. Inspect **Authenticated Nextcloud Event** for `body.user.uid`, `body.event.class`, and the node or target path. Upload `fixtures/v2/sales.xlsx` as owner and choose **Replace**. The tested first upload emitted `NodeCreatedEvent` and `NodeWrittenEvent`, and the overwrite emitted `NodeWrittenEvent`. The rename listener also handles uploads that move a staging file into the configured path. Identify real events by the owner UID and timestamp. Confirm that one publishes v2 and that duplicate deliveries skip the same version. [Nextcloud webhook listeners](https://docs.nextcloud.com/server/stable/admin_manual/webhook_listeners/index.html)

## Query the data in Metabase

1. Open Metabase and create the initial Metabase admin account. Add a **PostgreSQL** data source with host `postgres`, port `5432`, database `ANALYTICS_DB`, user `bridge_reader`, password `ANALYTICS_READER_PASSWORD`, and SSL disabled. If selecting schemas to sync, include `data`.
2. Choose **New → SQL query**, select the analytics database, and save the following as **Published sales orders** with a table visualization.

```sql
SELECT order_id, customer_name, order_date, amount
FROM data.orders
ORDER BY order_id;
```

| Fixture | order_id | customer_name | order_date | amount |
| --- | ---: | --- | --- | ---: |
| v1 | 1001 | Avery Lee | 2026-01-05 | 120.50 |
| v1 | 1002 | Jordan Kim | 2026-01-06 | 75.00 |
| v2 | 1001 | Avery Lee | 2026-01-05 | 145.25 |
| v2 | 1003 | Morgan Diaz | 2026-01-07 | 50.75 |

After the webhook publishes v2, refresh the question. Order 1002 should be absent. Use the following SQL to check provenance, identity, and denial of writes. Run the final statement separately. Its false predicate keeps the probe from modifying any row even if permissions were configured incorrectly.

```sql
SELECT table_name, revision, source_path, file_version, trigger_name, row_count, published_at
FROM data.snapshot;

SELECT current_user; -- Expect bridge_reader
UPDATE data.orders SET amount = amount WHERE false; -- Expect permission denied
```

## Finish the acceptance checks

- Overwrite with `fixtures/invalid/sales.xlsx`. Its header is `total` in place of `amount`. Confirm the validation error in n8n, then refresh the question and verify v2 rows and provenance remain available.
- Restore v2 and send two authenticated deliveries in quick succession, or enable the schedule and upload while it is due. Compare execution results and the snapshot row for `orders`. After the new version publishes, repeated imports should be `unchanged` and leave its revision unchanged.
- Run `docker compose restart`. Once healthy, check that the Nextcloud files, published workflows, saved Metabase question, and PostgreSQL snapshot survived. The separate volume mounts can be checked in `docker compose config`. In PostgreSQL, `SELECT datname FROM pg_database WHERE NOT datistemplate;` should show `analytics` and PostgreSQL's built-in `postgres` maintenance database.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| WebDAV 401 or 403 on GET | Confirm the reader username, app password, accepted share, and configured reader DAV path. A 403 on PUT is expected. |
| Wrong host, connection refused, or invalid trusted domain | Use service DNS names and container ports inside Compose. Nextcloud trusts `nextcloud`, `localhost`, and loopback. Check `docker compose ps` and the service logs. |
| Webhook 404 or auth error | Publish the webhook and use its production path. Check the internal destination, the header name and value, and the synthetic request. |
| Synthetic works, real event absent | Check the listener list, owner event path, enabled app, Cron mode, and `allow_local_remote_servers`. Run `php -f cron.php` as shown above and inspect the Nextcloud log at `/var/www/html/data/nextcloud.log`. |
| PostgreSQL is unhealthy or login fails | Run `docker compose logs postgres`. Check initialization, database name and role password, TCP host `postgres`, and whether a previous volume predates your environment settings. |
| Workbook rejected | Verify the `Orders` sheet, header names, and cell types. Open the failed child execution to see the validation message. |

See [VERIFICATION.md](VERIFICATION.md) for the recorded implementation checks.

