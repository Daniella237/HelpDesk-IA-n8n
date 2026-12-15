# Start the HelpDesk IA stack (n8n + Postgres + Baserow + Mailpit) on Windows.
# Creates .env from .env.example on first run, with random secrets.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if (-not (Test-Path .env)) {
    Write-Host 'Creating .env from .env.example (random secrets)'
    $content = Get-Content .env.example -Raw
    foreach ($key in 'POSTGRES_PASSWORD', 'N8N_ENCRYPTION_KEY', 'BASEROW_ADMIN_PASSWORD') {
        $secret = [guid]::NewGuid().ToString('N')
        $content = $content -replace "(?m)^$key=change-me", "$key=$secret"
    }
    [IO.File]::WriteAllText((Join-Path $PWD '.env'), $content)
}

if (-not (Select-String -Path .env -Pattern '^GEMINI_API_KEY=.' -Quiet)) {
    Write-Warning 'GEMINI_API_KEY is empty in .env: the AI will always use the fallback branch.'
    Write-Warning 'Get a free key at https://aistudio.google.com/apikey, put it in .env, then run this script again.'
}

docker compose up -d
if ($LASTEXITCODE -ne 0) { throw 'docker compose up failed' }

Write-Host 'Waiting for services to be healthy...'
$ready = $false
for ($i = 0; $i -lt 120; $i++) {
    $n8n = docker compose ps n8n --format '{{.Health}}'
    $baserow = docker compose ps baserow --format '{{.Health}}'
    if ($n8n -eq 'healthy' -and $baserow -eq 'healthy') { $ready = $true; break }
    Start-Sleep -Seconds 5
}
if (-not $ready) { throw 'n8n or Baserow did not become healthy in time. Check: docker compose logs baserow' }

Write-Host 'Seeding Baserow (idempotent: existing data is kept)...'
docker compose run --rm seed
if ($LASTEXITCODE -ne 0) { throw 'Baserow seed failed' }
# n8n reads the table ids from .env: recreate it if they changed
docker compose up -d n8n
for ($i = 0; $i -lt 30; $i++) {
    if ((docker compose ps n8n --format '{{.Health}}') -eq 'healthy') { break }
    Start-Sleep -Seconds 3
}

Write-Host 'Importing credentials and workflows into n8n (repository version wins)...'
& (Join-Path $PSScriptRoot 'n8n-import.ps1')

$envVars = @{}
Get-Content .env | Where-Object { $_ -match '^\w+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $envVars[$k] = $v }
Write-Host ''
Write-Host "n8n      : http://localhost:$($envVars.N8N_PORT)"
Write-Host "Baserow  : http://localhost:$($envVars.BASEROW_PORT)"
Write-Host "Mailpit  : http://localhost:$($envVars.MAILPIT_UI_PORT)"
docker compose ps
