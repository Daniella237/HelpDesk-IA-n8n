#!/bin/sh
# Entrypoint of the n8n container (see docker-compose.yml).
# 1. Loads the Baserow table ids + API token written by the seed (shared volume /runtime).
# 2. Imports credentials + workflows/*.json and publishes them when needed: first start, or when the
#    workflows, the import script or the configuration changed since the last import.
#    n8n 3 creates its encryption key at the first server start, so the import needs a running
#    server: n8n is started in the background, the import runs, then n8n is stopped.
# 3. Starts n8n normally (it loads the published workflows: form, schedules...).
set -e

if [ -f /runtime/baserow.env ]; then
  set -a
  . /runtime/baserow.env
  set +a
fi

STAMP=/home/node/.n8n/.helpdesk-import.md5
CURRENT=$( (cat /home/node/workflows/*.json /opt/helpdesk/import-inside.sh;
            env | grep -E '^(GEMINI_API_KEY|BASEROW_API_TOKEN|BASEROW_INTERNAL_URL)=' | sort) | md5sum | cut -d' ' -f1)

if [ "$CURRENT" != "$(cat "$STAMP" 2>/dev/null)" ]; then
  echo "[helpdesk] Workflows or configuration changed: importing them into n8n..."
  n8n start &
  N8N_PID=$!
  i=0
  until wget -qO- http://localhost:5678/healthz > /dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -gt 90 ]; then echo "[helpdesk] n8n did not start in 3 minutes" >&2; exit 1; fi
    sleep 2
  done
  tr -d '\r' < /opt/helpdesk/import-inside.sh | sh
  kill "$N8N_PID"
  wait "$N8N_PID" || true
  echo "$CURRENT" > "$STAMP"
  echo "[helpdesk] Import done, starting n8n."
fi

exec /docker-entrypoint.sh
