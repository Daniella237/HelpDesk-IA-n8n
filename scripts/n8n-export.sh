#!/usr/bin/env sh
# Exports the HelpDesk workflows (ids "Hd...") from n8n to workflows/*.json, to be committed.
set -e
cd "$(dirname "$0")/.."
docker compose exec -T n8n sh < scripts/n8n/export-inside.sh
