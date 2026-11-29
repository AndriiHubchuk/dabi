# Import workflows

Configure Basic Auth on **Download Workbook** and the same Postgres credential on both database nodes. Keep secrets in n8n credentials.

## Shared Import inputs

Call **Shared Import** with an Execute Sub-workflow node and wait for completion. Each execution imports one file into one destination.

| Input | Meaning |
| --- | --- |
| `nextcloud_url` | Required HTTP(S) installation base URL, including any installation subdirectory. A trailing slash is optional. |
| `source_path` | Required URL-encoded WebDAV path relative to that base, starting with `/`. Do not repeat the installation subdirectory. |
| `target_table` | Required destination name in the `data` schema. |
| `trigger_name` | Required label recorded in publication metadata. |
| `csv_delimiter` | Optional CSV delimiter; defaults to `;`. |
| `sheet_name` | Optional XLSX worksheet; blank selects the first sheet. |

For example, a caller can supply:

```json
{
  "nextcloud_url": "https://files.example.com/nextcloud",
  "source_path": "/remote.php/dav/files/reader/Reports/inventory.csv",
  "target_table": "inventory",
  "trigger_name": "inventory-sync",
  "csv_delimiter": ";",
  "sheet_name": ""
}
```

Validation runs before database access or download. The effective download URL participates in the version hash: switching servers or installation paths reimports the file even when both return the same ETag.

## Trigger adapters

**Schedule** and **Nextcloud Webhook** also expose a **Configured Request** sub-workflow trigger. Supply `nextcloud_url`, `source_folder`, `file_name`, and `target_table`, plus optional parser settings. `source_folder` is a URL-encoded reader WebDAV folder without a trailing slash; `file_name` is plain text and is encoded by the adapter. The adapters supply their own `trigger_name` and forward the configuration to **Shared Import**.

The webhook adapter additionally requires `event_folder` (the owner's literal folder path without a trailing slash) and `body` (the original Nextcloud event object). It accepts create, write, and rename events only for the configured file.

For scheduled execution or direct Nextcloud delivery, fill **Configure Source** with values or expressions from your configuration source. Required fields are empty in the templates. Read only event data from the webhook body, not connection settings.

The native schedule defaults to one minute; configure its interval in **Every Minute**. The native webhook route defaults to `nextcloud-import`; select a unique route and Header Auth credential in **Authenticated Nextcloud Event**, then register listeners for that route. These trigger settings are set before publishing, not per execution.

Select **Shared Import** in each adapter's **Run Shared Import** node. Use a separate shared workflow copy when a source needs different credentials.

## File format

The filename extension selects CSV or XLSX. CSV must be UTF-8; BOM and quoted fields are supported. The first row supplies unique text headers. Blank cells become NULL; files with no data rows are rejected.

Column types are inferred from nonblank values: numbers with decimal points or commas, ISO or `DD.MM.YYYY` dates, and local timestamps are recognized. Mixed columns become text. Numeric identifiers lose leading zeros; use a custom workflow with explicit text types when those zeros matter.
