#!/usr/bin/env sh
# Start the HelpDesk IA stack (n8n + Postgres + Baserow + Mailpit).
# Creates .env from .env.example on first run, with random secrets.
set -e
cd "$(dirname "$0")/.."

if [ ! -f .env ]; then
  echo "Creating .env from .env.example (random secrets)"
  cp .env.example .env
  for key in POSTGRES_PASSWORD N8N_ENCRYPTION_KEY BASEROW_ADMIN_PASSWORD; do
    secret=$(LC_ALL=C tr -dc 'a-f0-9' < /dev/urandom | head -c 32)
    sed -i.bak "s|^${key}=change-me|${key}=${secret}|" .env
  done
  rm -f .env.bak
fi

if ! grep -q '^GEMINI_API_KEY=.' .env; then
  echo "WARNING: GEMINI_API_KEY is empty in .env: the AI will always use the fallback branch."
  echo "         Get a free key at https://aistudio.google.com/apikey, put it in .env, then run this script again."
fi

docker compose up -d

echo "Waiting for services to be healthy..."
ready=0
for i in $(seq 1 120); do
  n8n=$(docker compose ps n8n --format '{{.Health}}')
  baserow=$(docker compose ps baserow --format '{{.Health}}')
  if [ "$n8n" = "healthy" ] && [ "$baserow" = "healthy" ]; then ready=1; break; fi
  sleep 5
done
if [ "$ready" != "1" ]; then
  echo "n8n or Baserow did not become healthy in time. Check: docker compose logs baserow" >&2
  exit 1
fi

echo "Seeding Baserow (idempotent: existing data is kept)..."
docker compose run --rm seed
# n8n reads the table ids from .env: recreate it if they changed
docker compose up -d n8n
for i in $(seq 1 30); do
  [ "$(docker compose ps n8n --format '{{.Health}}')" = "healthy" ] && break
  sleep 3
done

echo "Importing credentials and workflows into n8n (repository version wins)..."
sh scripts/n8n-import.sh

. ./.env
echo ""
echo "n8n      : http://localhost:${N8N_PORT}"
echo "Baserow  : http://localhost:${BASEROW_PORT}"
echo "Mailpit  : http://localhost:${MAILPIT_UI_PORT}"
docker compose ps
