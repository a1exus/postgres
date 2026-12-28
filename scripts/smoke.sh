#!/usr/bin/env bash
# End-to-end smoke test. Runs from a clean state, leaves the env up.
# Usage: scripts/smoke.sh

set -euo pipefail

ENV_FILE="${ENV_FILE:-.env.example}"

# Base stack only: the override needs an external Traefik network.
export COMPOSE_FILE=docker-compose.yaml

echo "==> docker compose config (base, base + override)"
docker compose --env-file "$ENV_FILE" config -q
docker compose --env-file "$ENV_FILE" -f docker-compose.yaml -f docker-compose.override.yaml config -q

echo "==> docker compose up -d"
docker compose --env-file "$ENV_FILE" up -d

echo "==> waiting for postgres healthy"
for i in {1..30}; do
  status=$(docker inspect -f '{{.State.Health.Status}}' postgres 2>/dev/null || echo "starting")
  [[ "$status" == "healthy" ]] && break
  sleep 1
done
[[ "$status" == "healthy" ]] || { echo "postgres never became healthy"; exit 1; }

echo "==> psql SELECT version()"
docker compose exec -T postgres psql -U postgres -c "SELECT version();" >/dev/null

echo "==> pgadmin ping"
for i in {1..40}; do
  docker compose exec -T pgadmin wget -qO- http://localhost:80/misc/ping >/dev/null 2>&1 && break
  sleep 1
done
docker compose exec -T pgadmin wget -qO- http://localhost:80/misc/ping >/dev/null

echo "==> OK"
