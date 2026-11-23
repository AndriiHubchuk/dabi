param([ValidatePattern('^[^<>:"/\\|?*\x00-\x1F]+\.xlsx$')] [string]$FileName = 'sales.xlsx')

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression

$namespace = 'http://schemas.openxmlformats.org'
$commonEntries = @{
    '[Content_Types].xml' = "<Types xmlns='$namespace/package/2006/content-types'><Default Extension='rels' ContentType='application/vnd.openxmlformats-package.relationships+xml'/><Default Extension='xml' ContentType='application/xml'/><Override PartName='/xl/workbook.xml' ContentType='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml'/><Override PartName='/xl/worksheets/sheet1.xml' ContentType='application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml'/></Types>"
    '_rels/.rels' = "<Relationships xmlns='$namespace/package/2006/relationships'><Relationship Id='rId1' Type='$namespace/officeDocument/2006/relationships/officeDocument' Target='xl/workbook.xml'/></Relationships>"
    'xl/workbook.xml' = "<workbook xmlns='$namespace/spreadsheetml/2006/main' xmlns:r='$namespace/officeDocument/2006/relationships'><sheets><sheet name='Orders' sheetId='1' r:id='rId1'/></sheets></workbook>"
    'xl/_rels/workbook.xml.rels' = "<Relationships xmlns='$namespace/package/2006/relationships'><Relationship Id='rId1' Type='$namespace/officeDocument/2006/relationships/worksheet' Target='worksheets/sheet1.xml'/></Relationships>"
}
$headers = @('order_id', 'customer_name', 'order_date', 'amount')
$fixtures = [ordered]@{
    v1 = @($headers, @(1001, 'Avery Lee', '2026-01-05', 120.50), @(1002, 'Jordan Kim', '2026-01-06', 75.00))
    v2 = @($headers, @(1001, 'Avery Lee', '2026-01-05', 145.25), @(1003, 'Morgan Diaz', '2026-01-07', 50.75))
    invalid = @(@('order_id', 'customer_name', 'order_date', 'order_id'), @(1001, 'Avery Lee', '2026-01-05', 155.00))
}
foreach ($version in $fixtures.Keys) {
    $folder = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'fixtures') $version
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $path = Join-Path $folder $FileName
    $rows = @($fixtures[$version])
    $xmlRows = for ($index = 0; $index -lt $rows.Count; $index++) {
        $number = $index + 1
        $cells = for ($column = 0; $column -lt $rows[$index].Count; $column++) {
            $reference = "$([char](65 + $column))$number"
            $value = $rows[$index][$column]
            if ($value -is [string]) {
                "<c r='$reference' t='inlineStr'><is><t>$([Security.SecurityElement]::Escape($value))</t></is></c>"
            } else {
                "<c r='$reference'><v>$($value.ToString([Globalization.CultureInfo]::InvariantCulture))</v></c>"
            }
        }
        "<row r='$number'>$($cells -join '')</row>"
    }
    $entries = $commonEntries.Clone()
    $entries['xl/worksheets/sheet1.xml'] = "<worksheet xmlns='$namespace/spreadsheetml/2006/main'><dimension ref='A1:D$($rows.Count)'/><sheetData>$($xmlRows -join '')</sheetData></worksheet>"

    $stream = [IO.File]::Create($path)
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($name in ($entries.Keys | Sort-Object)) {
                $entry = $archive.CreateEntry($name)
                $entry.LastWriteTime = [DateTimeOffset]'2000-01-01T00:00:00Z'
                $writer = [IO.StreamWriter]::new($entry.Open())
                try { $writer.Write($entries[$name]) } finally { $writer.Dispose() }
            }
        } finally { $archive.Dispose() }
    } finally { $stream.Dispose() }
    Write-Host "Created fixtures/$version/$FileName"
}
