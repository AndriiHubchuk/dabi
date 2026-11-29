# Verification record

## CSV and XLSX import

Ran the extraction and validation branches in a disposable n8n 2.48.6 container with mocked download and database nodes. The CSV check used a UTF-8 BOM, semicolon delimiters, a quoted field, a blank cell, and decimal commas. The XLSX check used the orders fixture and default first-sheet selection. Node.js checks covered duplicate headers, missing data rows, and reimport after a delimiter change. A separate PostgreSQL 19 run verified the documented function update and publication into columns of type `date`, `timestamp without time zone`, and `numeric`.

## Automatic n8n examples

Built the n8n image and started it in an isolated Docker container with fresh state. The three example workflows were visible to the newly created owner and were unpublished. Renamed the schedule workflow, restarted n8n, and confirmed the edit and all three workflow IDs persisted. Checked both Compose configurations and exercised the filename and target-table mappings with a filename containing spaces and a hash.

## Repository layout

Validated both Compose configurations and the workflow mount (then `lab/workflows/`, now `services/n8n/workflows/`). Regenerated all three workbooks under `lab/fixtures/` and checked the PowerShell scripts and workflow JSON. The browser and n8n checks below record the original layout and fixed-table implementation.

## Original integration lab

This section preserves the commands, historical names, and results from the earlier fixed-table implementation. Use the [current lab README](README.md) for setup, and the [PostgreSQL documentation](../services/postgres/README.md#verification) for verification of the current role configuration.

Docker Desktop with Linux containers and Docker Compose v5.6.1, 2026-11-20. The Docker engine was initially stopped and required execution outside the workspace sandbox. The checks below ran after it started.

| Check or command | Observed result |
| --- | --- |
| `docker compose --env-file .env.example config --quiet` | Passed. |
| `docker compose --env-file .env.example -p source-bridge-fresh up -d --build --wait` with host ports 18080, 15678, and 13000 | All four services became healthy on new volumes. Nextcloud reported `installed: true` and version 35.0.3. |
| Open the three browser URLs in Chrome | Nextcloud, n8n, and Metabase loaded. |
| `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/New-Fixtures.ps1` | Generated v1, v2, and the invalid workbook with an `Orders` sheet. A second run reproduced all three SHA-256 values. |
| `scripts/Test-WebDav.ps1` after granting the reader view-only access | Inside n8n, `PROPFIND` returned 207, `GET` returned 200 with an ETag and the fixture's SHA-256, and a `PUT` of the same bytes returned 403. |
| `docker compose --env-file .env.example exec -T n8n n8n import:workflow --separate --input=/workflows` | Imported three workflows. After credential binding and publishing, scheduled execution published v1, then reported `unchanged` on the next tick. The Metabase saved question returned 1001 and 1002. |
| `scripts/Invoke-NextcloudWebhook.ps1 -Action Register` and authenticated synthetic requests | Three listeners registered through the OCS API. Two simultaneous authenticated requests returned 200 and both executions reported `unchanged`. An authenticated unrelated-file event stopped at the file filter. The unauthenticated request was rejected. |
| Nextcloud Files UI, with n8n schedule unpublished. Triggered a job pass with `docker compose exec --user www-data nextcloud php -f cron.php`. | A first upload produced owner `NodeCreatedEvent` and `NodeWrittenEvent`. The first event published and the duplicate skipped. Overwriting with v2 produced owner `NodeWrittenEvent`, which published 1001 at 145.25 and 1003 at 50.75. The saved question showed those two rows. |
| Upload the missing-header fixture in Nextcloud Files, then test a download with the file temporarily moved aside | The invalid workbook failed in **Validate Snapshot** with a missing `amount` header. The missing-file request failed in **Download Workbook**. Metabase continued to return v2 in both cases. |
| Test stale revision and duplicate SQL insert through `analytics.publish_snapshot` using `bridge_writer` | The stale call returned `stale`. A duplicate-key error during a current-revision call rolled the statement back. Revision 3 and both v2 rows survived. |
| Query `current_user` in Metabase and run `UPDATE analytics.orders SET amount=amount WHERE false` in `psql` as `bridge_reader` | Metabase reported `bridge_reader`. PostgreSQL returned `permission denied for table orders` on the UPDATE. The only non-template databases were `analytics` and the built-in `postgres` maintenance database. |
| Evaluate the import workflow's Code nodes with Node.js | Duplicate order IDs, invalid dates, and text amounts failed validation. A header-only sheet produced an empty row set. A response without an ETag produced the expected SHA-256. |
| Restore v2 in the Nextcloud Files UI and wait for the regular Nextcloud cron job | The scheduled cron pass delivered the create and write events. The first published the restored ETag and the second reported `unchanged`. |
| `docker compose --env-file .env.example restart` | All four services returned to healthy. The Nextcloud share, reader app password, and exact v2 workbook bytes persisted. The three n8n workflows, publication states, and history persisted. The Metabase saved question still showed the two v2 rows from PostgreSQL in Chrome. |

Chrome automation exercised Nextcloud Files uploads and the overwrite dialog. Test account provisioning, credential binding, and setup of the saved Metabase question used the applications' local APIs. The initial scheduled run read a v1 fixture uploaded through authenticated WebDAV. A separate v1 upload through the browser verified the first-upload webhook events.

