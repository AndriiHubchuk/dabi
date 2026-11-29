# Integration lab

Nextcloud supplies CSV and XLSX files to n8n, which publishes snapshots to PostgreSQL for Metabase. Requires Docker with Linux containers, Compose v2+, and PowerShell 5.1 or 7.

All five services use published images without a build step: n8n, PostgreSQL 17, Metabase, Nextcloud, and `nextcloud-cron`. The cron service uses the same Nextcloud image and runs `/cron.sh` against the shared Nextcloud volume.

## Start and stop

From the repository root:

```powershell
if (!(Test-Path -LiteralPath lab/.env)) { Copy-Item lab/.env.example lab/.env }
```

Edit `lab/.env`: replace password placeholders with separate random secrets and set a persistent `N8N_ENCRYPTION_KEY`. Keep the key with backups. Then start the lab:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./lab/compose.ps1
```

The launcher selects both Compose files and `lab/.env` by absolute path. With no arguments it runs `up -d --wait`; append `ps`, `logs -f`, `stop`, or other Compose arguments as needed.

Check the deployment with `powershell -NoProfile -ExecutionPolicy Bypass -File ./lab/compose.ps1 ps`. The application services should be healthy and `nextcloud-cron` running; it has no healthcheck or exposed port.

| Service | Browser URL | Internal address |
| --- | --- | --- |
| Nextcloud | `http://localhost:18080` | `http://nextcloud:80` |
| n8n | `http://localhost:15678` | `http://n8n:5678` |
| Metabase | `http://localhost:13000` | `http://metabase:3000` |
| PostgreSQL | Internal only | `postgres:5432` |

The `dabi-lab` project has separate ports, network, and volumes and can run alongside the main deployment. Override ports in `lab/.env`. `stop` and `down` preserve volumes; `down --volumes` deletes all lab data.

Run the remaining commands from `lab/`. Define the helper again when opening a new PowerShell session:

```powershell
Set-Location lab
function Invoke-LabCompose { powershell -NoProfile -ExecutionPolicy Bypass -File ./compose.ps1 @args }
```

## Prepare Nextcloud

1. Sign in with `NEXTCLOUD_ADMIN_USER` and `NEXTCLOUD_ADMIN_PASSWORD` from `.env`. Create ordinary users `owner` and `reader`.
2. As `owner`, create `Import Lab` in Files and share it with `reader` with view-only permissions.
3. As `reader`, accept the share and create an app password under **Personal settings → Security → Devices & sessions** for n8n's Basic Auth credential.

If app-password creation fails in the UI, use:

```powershell
Invoke-LabCompose exec --user www-data nextcloud php occ user:auth-tokens:add --name="WebDAV import" reader
```

Generate fixtures:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-Fixtures.ps1
```

Upload `fixtures/v1/sales.xlsx` to `Import Lab` as `owner`, then check reader access:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Test-WebDav.ps1
```

The access check expects `PROPFIND 207`, `GET 200`, and `PUT 403`. For another reader or file, pass `-Reader` and `-DavPath`; fixture generation accepts `-FileName`.

## Configure n8n

1. Create the n8n owner account. The three workflows are imported as unpublished drafts on first startup.
2. In **Shared Import → Download Workbook**, select a Basic Auth credential for `reader` and its app password. On both Postgres nodes, select the same credential: host `postgres`, port `5432`, SSL disabled. Use the values of `ANALYTICS_DB`, `ANALYTICS_WRITER_USER`, and `ANALYTICS_WRITER_PASSWORD` from `.env` for database, username, and password.
3. In both trigger workflows, switch the fields below in **Configure Source** to fixed values and enter the lab configuration. Keep `trigger_name` as supplied by each template:

| Field | Value |
| --- | --- |
| `nextcloud_url` | `http://nextcloud` |
| `source_folder` | `/remote.php/dav/files/reader/Import%20Lab` |
| `file_name` | `sales.xlsx` |
| `target_table` | `orders` |
| `csv_delimiter` | `;` |
| `sheet_name` | Empty, for the first sheet |
| `event_folder` | `/owner/files/Import Lab` — webhook only |

4. Publish **Shared Import**. In each **Run Shared Import** node, select it, check the input mappings, and keep **Wait for completion** enabled.
5. Publish **Schedule**. Its default interval is one minute; configure it in **Every Minute**. In Executions, expect `published` with two rows, then `unchanged` on the next run.

See the [workflow contract](../services/n8n/workflows/README.md) for input parameters and parsing rules. To import [catalog.csv](samples/catalog.csv), upload it to the same folder, duplicate Schedule, and set `file_name=catalog.csv` and `target_table=catalog`. Use a separate target table for each independent file.

## Configure the webhook

1. Unpublish Schedule to isolate webhook execution. In **Nextcloud Webhook → Authenticated Nextcloud Event**, set the path to `sales` and select a Header Auth credential with name `X-Webhook-Token` and a random secret. Publish the workflow.
2. Enable Nextcloud event delivery:

```powershell
Invoke-LabCompose exec --user www-data nextcloud php occ app:enable webhook_listeners
Invoke-LabCompose exec --user www-data nextcloud php occ background:cron
Invoke-LabCompose exec --user www-data nextcloud php occ config:system:set allow_local_remote_servers --type=boolean --value=true
```

3. Create an app password for the Nextcloud administrator, then register listeners. The script prompts for that password and the webhook secret:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-NextcloudWebhook.ps1 -Action Register
Invoke-LabCompose exec --user www-data nextcloud php occ webhook_listeners:list
```

Listeners deliver to `http://n8n:5678/webhook/sales` and match the owner's exact file path. For custom settings, pass `-AdminUser`, `-NextcloudUrl`, `-OwnerPath`, or `-WebhookPath`. When changing host ports, pass `-NextcloudUrl http://localhost:<port>` for registration and `-N8nUrl http://localhost:<port>` for synthetic events; the internal listener address stays the same. A second webhook workflow needs a unique route and matching listeners. Send a synthetic event with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/Invoke-NextcloudWebhook.ps1 -Action Synthetic
```

Use `-IgnoreFile` to confirm unrelated files are filtered out. Overwrite the file with `fixtures/v2/sales.xlsx`; expect publication within the five-minute cron interval. To process queued events immediately:

```powershell
Invoke-LabCompose exec --user www-data nextcloud php -f cron.php
```

## Query in Metabase

Add PostgreSQL with host `postgres`, port `5432`, and SSL disabled. Use the values of `ANALYTICS_DB`, `ANALYTICS_READER_USER`, and `ANALYTICS_READER_PASSWORD` from `.env` for database, username, and password. Include the `data` schema when syncing.

```sql
SELECT order_id, customer_name, order_date, amount
FROM data.orders
ORDER BY order_id;
```

The v1 fixture contains orders 1001 and 1002; v2 replaces them with 1001 and 1003. The invalid fixture must fail without replacing published rows. See the [PostgreSQL contract](../services/postgres/README.md) for snapshot metadata and publication behavior.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| WebDAV 401 or 403 on GET | Reader credentials, accepted share, and DAV path. A 403 on PUT is expected. |
| Connection refused | `Invoke-LabCompose ps` and `logs`; use internal service addresses inside workflows. |
| Webhook 404 or authentication error | Published route, header credential, and matching listener configuration. |
| Synthetic event works, real event missing | Listener list, owner path, Cron mode, and `allow_local_remote_servers`. Inspect `Invoke-LabCompose logs nextcloud-cron` or run cron manually. |
| PostgreSQL login fails | Database and role settings in `.env` and n8n credentials. Roles are initialized on a fresh volume. |
| File rejected | Unique headers, nonempty data rows, delimiter, and worksheet selection. Inspect the failed n8n node. |
