#!/bin/sh
# Runs INSIDE the n8n container (piped by scripts/n8n-import.*).
# 1. Creates/updates the n8n credentials from the container environment (.env) - no secret in the repo.
# 2. Imports every workflow of /home/node/workflows (same ids => existing workflows are overwritten).
set -e
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/credentials.json" <<EOF
[
  {
    "id": "baserowNorthwind",
    "name": "Baserow - Northwind HelpDesk database (API token)",
    "type": "baserowTokenApi",
    "data": { "host": "${BASEROW_INTERNAL_URL:-http://baserow}", "token": "${BASEROW_API_TOKEN}" }
  },
  {
    "id": "smtpMailpit",
    "name": "SMTP - Mailpit local mail catcher",
    "type": "smtp",
    "data": { "host": "mailpit", "port": 1025, "secure": false, "disableStartTls": true, "user": "northwind-it-helpdesk", "password": "local-mailpit-accepts-any-password" }
  },
  {
    "id": "geminiApi",
    "name": "Google Gemini - AI Studio API key (free tier)",
    "type": "googlePalmApi",
    "data": { "host": "https://generativelanguage.googleapis.com", "apiKey": "${GEMINI_API_KEY}" }
  }
]
EOF

if [ -z "$BASEROW_API_TOKEN" ]; then
  echo "BASEROW_API_TOKEN is empty: run the seed first (docker compose run --rm seed)" >&2
  exit 1
fi
if [ -z "$GEMINI_API_KEY" ]; then
  echo "WARNING: GEMINI_API_KEY is empty in .env - the AI nodes will fail (fallback branch + manual_review)" >&2
fi

n8n import:credentials --input="$TMP/credentials.json"
n8n import:workflow --separate --input=/home/node/workflows

# Publish (activate) the workflows: sub-workflows first (n8n refuses to publish a workflow whose
# sub-workflows are not published), then the error workflow, then the main workflows.
# The running n8n instance picks the change up on restart (done by scripts/n8n-import.*).
for id in $(ls /home/node/workflows | sed -n 's/^\(HdSub[A-Za-z0-9]*\)\.json$/\1/p') HdW0ErrorHandler \
          $(ls /home/node/workflows | sed -n 's/^\(HdW[1-9][A-Za-z0-9]*\)\.json$/\1/p'); do
  n8n publish:workflow --id="$id" 2>&1 | grep -iE "publish|error|cannot" || true
done
