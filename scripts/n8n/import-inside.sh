#!/bin/sh
# Runs INSIDE an n8n container: automatically by the "n8n-init" service of docker-compose.yml,
# or by scripts/n8n-import.* (re-import into the running n8n, followed by a restart).
# 1. Creates/updates the n8n credentials from the configuration - no secret in the repo.
# 2. Imports every workflow of /home/node/workflows (same ids => existing workflows are overwritten).
# 3. Publishes them.
set -e

# Table ids + API token written by the seed (shared Docker volume)
if [ -f /runtime/baserow.env ]; then
  set -a
  . /runtime/baserow.env
  set +a
fi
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
# sub-workflows are not published), then the error workflow W0, then the other workflows.
# Order: SUB, W0, then W2/W3/W4, then W1 last (W1 calls W2). The id is read inside each file.
# A running n8n instance picks the change up on restart (done by scripts/n8n-import.*).
for id in $(node -e '
  const fs = require("fs"), dir = "/home/node/workflows";
  const rank = (f) => f.startsWith("SUB ") ? 0 : f.startsWith("W0 ") ? 1 : f.startsWith("W1 ") ? 9 : 2;
  for (const f of fs.readdirSync(dir).filter((f) => f.endsWith(".json")).sort((a, b) => rank(a) - rank(b) || a.localeCompare(b)))
    console.log(JSON.parse(fs.readFileSync(dir + "/" + f, "utf8")).id);
'); do
  n8n publish:workflow --id="$id" 2>&1 | grep -iE "publish|error|cannot" || true
done
