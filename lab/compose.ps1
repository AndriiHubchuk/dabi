$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$environmentFile = Join-Path $PSScriptRoot '.env'
if (!(Test-Path -LiteralPath $environmentFile)) {
    throw 'Create lab/.env from lab/.env.example and set its secrets before running the lab.'
}
$composeArguments = if ($args.Count) { $args } else { @('up', '-d', '--build', '--wait') }
docker compose --env-file $environmentFile -f (Join-Path $root 'compose.yaml') -f (Join-Path $PSScriptRoot 'compose.yaml') @composeArguments
exit $LASTEXITCODE
