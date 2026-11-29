# Import workflows

These templates contain no deployment URL, account, folder, filename, or destination table. Configure credentials in n8n: Basic Auth on **Download Workbook** and the same Postgres credential on both database nodes. Connection secrets stay in credentials rather than workflow input.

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

For native scheduled execution or direct Nextcloud delivery, fill **Configure Source** in your deployed copy with values or expressions from your configuration source. Native triggers do not provide the import configuration themselves. Required fields are deliberately empty in the templates. Do not read connection settings from an untrusted webhook body; only the event belongs in `body`.

The native schedule defaults to one minute; configure its interval in **Every Minute**. The native webhook route defaults to `nextcloud-import`; select a unique route and Header Auth credential in **Authenticated Nextcloud Event**, then register listeners for that route. These trigger settings are set before publishing, not per execution.

Select the intended **Shared Import** workflow in each adapter's **Run Shared Import** node. Existing IDs keep the seeded templates linked; copies must select their own destination workflow. Credentials are bound to the deployed shared workflow. Use a separate deployed copy when a source needs different credentials.

Startup preserves previously imported workflows. Import updated templates into drafts and configure their inputs and credentials before publishing; restarting alone does not replace saved workflows.
