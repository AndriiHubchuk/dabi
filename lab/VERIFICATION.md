# Verification record

## CSV and XLSX import

Ran the extraction and validation branches in a disposable n8n 2.48.6 container with mocked download and database nodes. The CSV check used a UTF-8 BOM, semicolon delimiters, a quoted field, a blank cell, and decimal commas. The XLSX check used the orders fixture and default first-sheet selection. Node.js checks covered duplicate headers, missing data rows, and reimport after a delimiter change. A separate PostgreSQL 19 run verified publication into columns of type `date`, `timestamp without time zone`, and `numeric`.

## Automatic n8n examples

Built the n8n image and started it in an isolated Docker container with fresh state. The three example workflows were visible to the newly created owner and were unpublished. Renamed the schedule workflow, restarted n8n, and confirmed the edit and all three workflow IDs persisted. Checked both Compose configurations and exercised the filename and target-table mappings with a filename containing spaces and a hash.

## Repository layout

Validated both Compose configurations and the workflow mount. Regenerated all three workbooks under `lab/fixtures/` and checked the PowerShell scripts and workflow JSON.

