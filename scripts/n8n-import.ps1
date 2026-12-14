# Imports credentials (built from .env) and all workflows/*.json into n8n.
# WARNING: workflows with the same id are overwritten by the version of the repository.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
docker compose cp scripts/n8n/import-inside.sh n8n:/tmp/import-inside.sh
docker compose exec -T n8n sh -c "tr -d '\r' < /tmp/import-inside.sh | sh"
if ($LASTEXITCODE -ne 0) { throw 'n8n import failed' }
# Restart so that the running instance activates the published workflows (form, schedules)
docker compose restart n8n
Write-Host 'Import done. Wait a few seconds, then reload the n8n page (F5).'
