param(
    [Parameter(Mandatory)] [ValidateSet('Register', 'Synthetic')] [string]$Action,
    [string]$NextcloudUrl = 'http://localhost:8080',
    [string]$N8nUrl = 'http://localhost:5678',
    [ValidatePattern('^[a-zA-Z0-9_-]+$')] [string]$WebhookPath = 'source-bridge-sales',
    [string]$OwnerPath = '/bridge_owner/files/Bridge Lab/sales.xlsx',
    [string]$AdminUser = 'bridge_admin',
    [switch]$IgnoreFile
)
$ErrorActionPreference = 'Stop'
$secret = [PSCredential]::new('webhook', (Read-Host 'Webhook header secret' -AsSecureString))
$header = @{ 'X-Source-Bridge-Token' = $secret.GetNetworkCredential().Password }
$prefix = 'OCP\Files\Events\Node\Node'
if ($Action -eq 'Synthetic') {
    $path = if ($IgnoreFile) { '/bridge_owner/files/unrelated.xlsx' } else { $OwnerPath }
    $body = @{
        event = @{ class = "${prefix}WrittenEvent"; node = @{ path = $path } }
        user = @{ uid = 'synthetic'; displayName = 'Synthetic test' }
        time = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    } | ConvertTo-Json -Depth 5
    Invoke-RestMethod -Method Post -Uri "$N8nUrl/webhook/$WebhookPath" -Headers $header -ContentType 'application/json' -Body $body
    return
}

$password = Read-Host 'Nextcloud administrator app password' -AsSecureString
$admin = [PSCredential]::new($AdminUser, $password)
$basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(
    $AdminUser + ':' + $admin.GetNetworkCredential().Password
))
$endpoint = "$NextcloudUrl/ocs/v2.php/apps/webhook_listeners/api/v1/webhooks"
$adminHeaders = @{ 'OCS-APIRequest' = 'true'; Accept = 'application/json'; Authorization = "Basic $basic" }
foreach ($kind in @('Created', 'Written', 'Renamed')) {
    $eventPathKey = if ($kind -eq 'Renamed') { 'event.target.path' } else { 'event.node.path' }
    $body = @{
        httpMethod = 'POST'
        uri = "http://n8n:5678/webhook/$WebhookPath"
        event = "${prefix}${kind}Event"
        eventFilter = @{ $eventPathKey = $OwnerPath }
        headers = @{ 'Content-Type' = 'application/json' }
        authMethod = 'header'
        authData = $header
    } | ConvertTo-Json -Depth 5
    $result = Invoke-RestMethod -Method Post -Uri $endpoint -Headers $adminHeaders -ContentType 'application/json' -Body $body
    if ($result.ocs.meta.status -ne 'ok') { throw "Nextcloud rejected the $kind listener." }
    Write-Host "Registered $kind listener $($result.ocs.data.id)"
}
