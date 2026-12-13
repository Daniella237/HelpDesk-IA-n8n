# Exports the HelpDesk workflows (ids "Hd...") from n8n to workflows/*.json, to be committed.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
docker compose cp scripts/n8n/export-inside.sh n8n:/tmp/export-inside.sh
docker compose exec -T n8n sh -c "tr -d '\r' < /tmp/export-inside.sh | sh"
if ($LASTEXITCODE -ne 0) { throw 'n8n export failed' }
