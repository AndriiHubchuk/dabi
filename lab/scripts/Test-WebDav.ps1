param(
    [string]$Reader = 'bridge_reader',
    [string]$DavPath
)
$ErrorActionPreference = 'Stop'
if (!$DavPath) { $DavPath = '/remote.php/dav/files/' + [Uri]::EscapeDataString($Reader) + '/Import%20Lab/sales.xlsx' }
$password = Read-Host 'Nextcloud reader app password' -AsSecureString
$credential = [PSCredential]::new($Reader, $password)
$basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(
    $Reader + ':' + $credential.GetNetworkCredential().Password
))
$check = @'
const fs = require('node:fs');
const crypto = require('node:crypto');
const file = 'http://nextcloud/' + process.argv[1].replace(/^\/+/, '');
const folder = file.slice(0, file.lastIndexOf('/') + 1);
const authorization = 'Basic ' + fs.readFileSync(0, 'utf8').trim();

async function request(url, method, status, extra = {}) {
  const response = await fetch(url, {
    ...extra, method, redirect: 'manual',
    headers: { authorization, ...extra.headers },
  });
  console.log(method + ' HTTP ' + response.status);
  if (response.status !== status) throw new Error(method + ' expected HTTP ' + status);
  return response;
}

(async () => {
  const listing = await request(folder, 'PROPFIND', 207, { headers: { Depth: '1' } });
  if (!(await listing.text()).includes(file.split('/').at(-1))) throw new Error('Workbook missing from listing');
  const downloaded = await request(file, 'GET', 200);
  const bytes = Buffer.from(await downloaded.arrayBuffer());
  const hash = crypto.createHash('sha256').update(bytes).digest('hex');
  console.log('ETag: ' + (downloaded.headers.get('etag') || 'absent') + ', SHA-256: ' + hash);
  await request(file, 'PUT', 403, { body: bytes });
})().catch(error => { console.error(error.message); process.exitCode = 1; });
'@
$lab = Split-Path -Parent $PSScriptRoot
$root = Split-Path -Parent $lab
$basic | docker compose --env-file (Join-Path $lab '.env') -f (Join-Path $root 'compose.yaml') -f (Join-Path $lab 'compose.yaml') exec -T n8n node -e $check -- $DavPath
if ($LASTEXITCODE -ne 0) { throw 'WebDAV access check failed.' }
