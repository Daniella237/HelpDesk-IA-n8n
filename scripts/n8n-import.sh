#!/usr/bin/env sh
# Imports credentials (built from .env) and all workflows/*.json into n8n.
# WARNING: workflows with the same id are overwritten by the version of the repository.
set -e
cd "$(dirname "$0")/.."
docker compose exec -T n8n sh < scripts/n8n/import-inside.sh
# Restart so that the running instance activates the published workflows (form, schedules)
docker compose restart n8n
echo "Import done. Wait a few seconds, then reload the n8n page (F5)."
