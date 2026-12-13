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

docker compose up -d

echo "Waiting for services to be healthy..."
for i in $(seq 1 60); do
  n8n=$(docker compose ps n8n --format '{{.Health}}')
  baserow=$(docker compose ps baserow --format '{{.Health}}')
  if [ "$n8n" = "healthy" ] && [ "$baserow" = "healthy" ]; then break; fi
  sleep 5
done

echo "Seeding Baserow (idempotent: existing data is kept)..."
docker compose run --rm seed
# n8n reads the table ids from .env: recreate it if they changed
docker compose up -d n8n

. ./.env
echo ""
echo "n8n      : http://localhost:${N8N_PORT}"
echo "Baserow  : http://localhost:${BASEROW_PORT}"
echo "Mailpit  : http://localhost:${MAILPIT_UI_PORT}"
docker compose ps
