# Integration lab

Nextcloud stores tabular files. n8n imports CSV or XLSX files as complete snapshots into PostgreSQL. The walkthrough uses an Excel file for the orders demo and includes a separate CSV example with different columns.

The lab adds Nextcloud to the shared stack. Its image extends `nextcloud:35.0.3-apache` to run the bundled five-minute crontab alongside Apache. [Official image manifest](https://github.com/docker-library/official-images/blob/master/library/nextcloud) · [Server release](https://github.com/nextcloud-releases/server/releases/tag/v35.0.3)

## Prerequisites

Use Docker with Linux containers, Docker Compose v2 or later, a browser, and PowerShell (Windows PowerShell 5.1 or PowerShell 7). Start in the repository root, then stay in `lab/` after the first command. See the [project README](../README.md) for the reusable deployment. With PowerShell 7, use `pwsh` to launch the scripts.

## Start and stop

```powershell
Set-Location lab
if (!(Test-Path -LiteralPath .env)) { Copy-Item .env.example .env }
function Invoke-LabCompose { docker compose --env-file .env -f ../compose.yaml -f compose.yaml @args }
# Print a new random 32-byte hex value. Repeat independently for each secret.
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$bytes = New-Object byte[] 32
$rng.GetBytes($bytes)
[BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
$rng.Dispose()
# Edit .env and replace every placeholder before starting.
Invoke-LabCompose config --quiet
Invoke-LabCompose up -d --build --wait
Invoke-LabCompose ps
```

Store the n8n encryption key with your local backups and retain it across restarts. Generate a separate value for the webhook header secret and enter it when prompted during credential setup and listener registration. Keep local credentials and any secret-bearing exports in ignored files. PostgreSQL initialization runs only on a fresh volume. Subsequent role password changes require changing the roles in PostgreSQL and updating the corresponding credentials in n8n and Metabase.

The PostgreSQL usernames come from `ANALYTICS_ADMIN_USER`, `ANALYTICS_WRITER_USER`, and `ANALYTICS_READER_USER`. The Nextcloud reader in the walkthrough is a separate account.

The default project name is `dabi-lab`. To create a separate set of volumes, choose an unused `COMPOSE_PROJECT_NAME` in `.env` before startup. For an existing installation, retain its previous project name to reuse its volumes; see [existing deployments](../README.md#existing-deployments) for naming and webhook changes. When opening a new PowerShell session, return to `lab/` and define `Invoke-LabCompose` again.

| Service | Browser URL | Internal URL | Named volume and application state |
| --- | --- | --- | --- |
| Nextcloud | `http://localhost:8080` | `http://nextcloud:80` | `nextcloud_state` contains SQLite, configuration, and files under `/var/www/html` |
| n8n | `http://localhost:5678` | `http://n8n:5678` | `n8n_state` contains SQLite, encrypted credentials, workflows, execution history, and retry state under `/home/node/.n8n` |
| Metabase | `http://localhost:3000` | `http://metabase:3000` | `metabase_state` contains the embedded H2 app store with saved questions and data source configuration under `/metabase-data` |
| PostgreSQL | Internal only | `postgres:5432` | `postgres_state` contains the analytics cluster under `/var/lib/postgresql` |

This lab uses its own Compose project and named volumes. The n8n and Metabase host ports match the root deployment by default. Stop the root stack or change those two ports in the lab `.env` before running both. H2 and SQLite are used for this local lab. Use `Invoke-LabCompose stop` and `Invoke-LabCompose up -d` to stop and resume. `Invoke-LabCompose down` removes the containers and network and preserves the named volumes. **Destructive reset:** `Invoke-LabCompose down --volumes` deletes all application and analytics state.

## Prepare Nextcloud and the fixtures

1. Sign in to Nextcloud with `NEXTCLOUD_ADMIN_USER` and `NEXTCLOUD_ADMIN_PASSWORD` from `.env`. From the account menu, open **Accounts** and create two ordinary users, `bridge_owner` and `bridge_reader`.
2. Sign in as `bridge_owner`. In **Files**, create a folder called `Import Lab`, share it with `bridge_reader`, and set its permissions to view only. Disable editing, creating, deleting, and resharing if shown separately.
3. Sign in as `bridge_reader` in a separate browser profile, accept the share if prompted, and confirm that **Files** shows `Import Lab`. Under **Personal settings → Security → Devices & sessions**, create an app password named **WebDAV import**. Use that password for the Basic Auth credential in n8n.

If Nextcloud reports **Error while creating device token**, sign in again as `bridge_reader` in a private browser window. Use the reader's current Nextcloud login password if prompted to confirm. If the web form still fails, use Nextcloud's interactive CLI and copy the generated app password into n8n. [Nextcloud account and token commands](https://docs.nextcloud.com/server/stable/admin_manual/occ_users.html)

```powershell
Invoke-LabCompose exec --user www-data nextcloud php occ user:auth-tokens:add --name="WebDAV import" bridge_reader
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-Fixtures.ps1
```

Upload `fixtures/v1/sales.xlsx` to **Import Lab** through the owner's Files UI. Then verify the reader's access. All three fixtures use the same filename so later uploads can replace the file.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Test-WebDav.ps1
```

The WebDAV check runs inside the n8n container. It expects `PROPFIND 207` with the workbook listed, `GET 200` with an ETag or byte hash, and `PUT 403` when the reader tries to upload the same bytes to the existing workbook.

Each trigger has a **Configure Source** node. Enter the plain filename in `file_name` and the destination table in `target_table`. The workflow URL-encodes the filename for the download. To generate fixtures with another name, pass `-FileName` to `New-Fixtures.ps1`. If the workbook is in another directory, update `source_folder` to the reader's URL-encoded WebDAV folder and, for the webhook, `event_folder` to the owner's literal folder. Enter both folder paths without a trailing slash. To test a custom reader path, pass `-Reader` and `-DavPath` to `Test-WebDav.ps1`. [Nextcloud WebDAV operations](https://docs.nextcloud.com/server/stable/developer_manual/client_apis/WebDAV/basic.html)

The templates have no lab-specific defaults. For this walkthrough, configure both adapters with `nextcloud_url=http://nextcloud`, `source_folder=/remote.php/dav/files/bridge_reader/Import%20Lab`, `file_name=sales.xlsx`, and `target_table=orders`. For the webhook, also set `event_folder=/bridge_owner/files/Import Lab`. Keep `csv_delimiter=;` and `sheet_name` blank. Replace the input expressions in **Configure Source** with these lab values for native trigger execution, or supply the fields through **Configured Request** when calling from another workflow. See the [input contract](../services/n8n/workflows/README.md).

Assign a different target table to each independent file. Triggers with the same target table replace the same snapshot.

## Configure and publish the n8n workflows

1. Open n8n and create the initial n8n owner account. The three shared workflows from [`../services/n8n/workflows/`](../services/n8n/workflows/) are already available as unpublished workflows. The startup import runs once for each n8n state volume and skips any existing workflow with the same ID.
2. Open **Shared Import**. In **Download Workbook**, create a **Basic Auth** credential with username `bridge_reader` and its Nextcloud app password. In **Read Published Revision**, create a **Postgres** credential with host `postgres`, port `5432`, database `ANALYTICS_DB` (default `analytics`), user `ANALYTICS_WRITER_USER`, and password `ANALYTICS_WRITER_PASSWORD`. Use SSL **Disable** for the internal lab. Select the same credential in **Publish Snapshot**.
3. Save and publish **Shared Import** before publishing either trigger. In each trigger workflow's **Run Shared Import** node, confirm it selects **Shared Import**, maps `nextcloud_url`, `trigger_name`, `source_path`, `target_table`, and the parser settings, and waits for completion. Reselect the sub-workflow if the editor requires it.
4. Publish **Schedule**. The default interval is one minute. Change the interval in **Every Minute** and republish to apply it. `WORKFLOW_TIMEZONE` sets the instance default timezone.
5. Open **Executions**, wait for a successful scheduled run, and inspect **Run Shared Import**. It returns `trigger_name`, `file_version`, `status`, and `row_count`. Expect `published` with two rows, then `unchanged` with two rows on the next execution. Failed executions show the failing node and retain the results of completed stages. With a failed download, no downloaded file version exists.

The import selects the parser from the filename extension. In **Configure Source**, set `csv_delimiter` for CSV (default `;`) or `sheet_name` for XLSX (blank selects the first sheet). The CSV reader expects UTF-8, accepts a BOM, and honors quoted fields. The first record supplies unique text headers. Missing and blank cells become SQL NULL. A file with no data rows stops before publication.

Each column gets its type from all nonblank values. The validator recognizes ISO and `DD.MM.YYYY` dates, local dates with times, and numbers with a decimal point or comma. Mixed columns become text. Numeric strings become `numeric`, so use an explicit text mapping in a custom workflow if identifiers must retain leading zeros. The version check combines the download ETag or SHA-256 with the effective parser settings. Changing the delimiter or sheet selection makes the file eligible for reimport.

Duplicate **Schedule** to import another file. For example, upload [catalog.csv](samples/catalog.csv) to **Import Lab**, set `file_name=catalog.csv` and `target_table=catalog`, and publish the copy. All copies can share **Shared Import** and its credentials. To run a parallel webhook copy, set a unique **Webhook** path and register Nextcloud listeners with `-WebhookPath` and the matching full `-OwnerPath`.

If an earlier version of the workflows is already present, startup preserves it. To use the updated templates as well, import the JSON into new drafts in the editor, select the intended shared workflow in each caller, and reuse your credentials. For PostgreSQL volumes initialized before timestamp support was added, follow the [database upgrade instructions](../services/postgres/README.md#update-an-existing-database).

n8n queues production executions one at a time and each parent waits for its shared import to finish. PostgreSQL locks the snapshot row for the target table, checks the revision read before downloading, and replaces the rows and provenance in one transaction. A manual execution that loses a revision race returns `stale`. Start a fresh execution to read the current file again. A failed download, validation, or SQL transaction leaves the previous snapshot queryable. [n8n concurrency control](https://docs.n8n.io/hosting/scaling/concurrency-control/)

## Register and test the Nextcloud webhook

1. Unpublish **Schedule** to isolate the test. Open **Nextcloud Webhook**, set the path in **Authenticated Nextcloud Event** to `sales` for this walkthrough (the universal template uses `nextcloud-import`), create a **Header Auth** credential, set its name to `X-Webhook-Token`, and paste the generated secret as the value. Save and publish the workflow.
2. Enable the Nextcloud app, choose Cron background jobs, and allow the lab's Nextcloud container to call the private n8n endpoint.

```powershell
Invoke-LabCompose exec --user www-data nextcloud php occ app:enable webhook_listeners
Invoke-LabCompose exec --user www-data nextcloud php occ background:cron
Invoke-LabCompose exec --user www-data nextcloud php occ config:system:set allow_local_remote_servers --type=boolean --value=true
```

3. As the Nextcloud administrator, create a separate app password under **Personal settings → Security → Devices & sessions**. Register the listeners once. The script prompts for the admin app password and the webhook header secret. For customized values, pass `-AdminUser` or `-NextcloudUrl`. Pass the full owner file path as `-OwnerPath` and the receiver path as `-WebhookPath` if either differs from the example. A custom n8n host port only affects the synthetic check, where you can pass `-N8nUrl`.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-NextcloudWebhook.ps1 -Action Register
Invoke-LabCompose exec --user www-data nextcloud php occ webhook_listeners:list
```

Nextcloud sends JSON POST requests to `http://n8n:5678/webhook/sales` by default. The registration sets `Content-Type: application/json` so n8n parses the event body. Listeners match the exact owner path. The n8n receiver checks the header credential, event class, and path, then uses the configured reader WebDAV path. Allow up to about five minutes for the cron pass. For an immediate pass after an upload, run the lab's cron job manually.

```powershell
Invoke-LabCompose exec --user www-data nextcloud php -f cron.php
```

4. Test the receiver independently before overwriting the file. The accepted synthetic event should return HTTP 200 and create an `unchanged` execution. With `-IgnoreFile`, the request should reach the receiver and stop at **Configured File Event?**. A missing or wrong header should return an authentication error.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-NextcloudWebhook.ps1 -Action Synthetic
```

5. Verify real delivery with the schedule still unpublished. To inspect first-upload events, use a fresh target or temporarily move the existing file out of the folder, then upload v1 as owner with the listeners active. Inspect **Authenticated Nextcloud Event** for `body.user.uid`, `body.event.class`, and the node or target path. Upload `fixtures/v2/sales.xlsx` as owner and choose **Replace**. The tested first upload emitted `NodeCreatedEvent` and `NodeWrittenEvent`, and the overwrite emitted `NodeWrittenEvent`. The rename listener also handles uploads that move a staging file into the configured path. Identify real events by the owner UID and timestamp. Confirm that one publishes v2 and that duplicate deliveries skip the same version. [Nextcloud webhook listeners](https://docs.nextcloud.com/server/stable/admin_manual/webhook_listeners/index.html)

## Query the data in Metabase

1. Open Metabase and create the initial Metabase admin account. Add a **PostgreSQL** data source with host `postgres`, port `5432`, database `ANALYTICS_DB`, user `ANALYTICS_READER_USER`, password `ANALYTICS_READER_PASSWORD`, and SSL disabled. If selecting schemas to sync, include `data`.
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

SELECT current_user; -- Expect the value of ANALYTICS_READER_USER
UPDATE data.orders SET amount = amount WHERE false; -- Expect permission denied
```

## Finish the acceptance checks

- Overwrite with `fixtures/invalid/sales.xlsx`. It has a duplicate header. Confirm the validation error in n8n, then refresh the question and verify v2 rows and provenance remain available.
- Restore v2 and send two authenticated deliveries in quick succession, or enable the schedule and upload while it is due. Compare execution results and the snapshot row for `orders`. After the new version publishes, repeated imports should be `unchanged` and leave its revision unchanged.
- Run `Invoke-LabCompose restart`. Once healthy, check that the Nextcloud files, published workflows, saved Metabase question, and PostgreSQL snapshot survived. The separate volume mounts can be checked in `Invoke-LabCompose config`. In PostgreSQL, `SELECT datname FROM pg_database WHERE NOT datistemplate;` should show `analytics` and PostgreSQL's built-in `postgres` maintenance database.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| WebDAV 401 or 403 on GET | Confirm the reader username, app password, accepted share, and configured reader DAV path. A 403 on PUT is expected. |
| Wrong host, connection refused, or invalid trusted domain | Use service DNS names and container ports inside Compose. Nextcloud trusts `nextcloud`, `localhost`, and loopback. Check `Invoke-LabCompose ps` and the service logs. |
| Webhook 404 or auth error | Publish the webhook and use its production path. Check the internal destination, the header name and value, and the synthetic request. |
| Synthetic works, real event absent | Check the listener list, owner event path, enabled app, Cron mode, and `allow_local_remote_servers`. Run `php -f cron.php` as shown above and inspect the Nextcloud log at `/var/www/html/data/nextcloud.log`. |
| PostgreSQL is unhealthy or login fails | Run `Invoke-LabCompose logs postgres`. Check initialization, database name and role password, TCP host `postgres`, and whether a previous volume predates your environment settings. |
| File rejected | Check the CSV delimiter or XLSX sheet selection and confirm the first record contains unique headers. Open the failed child execution to see the validation message. |

See [VERIFICATION.md](VERIFICATION.md) for the recorded implementation checks.

