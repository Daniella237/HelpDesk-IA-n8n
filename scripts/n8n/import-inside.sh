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
    "name": "Baserow Northwind",
    "type": "baserowTokenApi",
    "data": { "host": "http://baserow", "token": "${BASEROW_API_TOKEN}" }
  },
  {
    "id": "smtpMailpit",
    "name": "SMTP Mailpit",
    "type": "smtp",
    "data": { "host": "mailpit", "port": 1025, "secure": false, "disableStartTls": true, "user": "helpdesk", "password": "local" }
  },
  {
    "id": "geminiApi",
    "name": "Google Gemini",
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
