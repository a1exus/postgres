# postgres

A standalone, reusable PostgreSQL local dev environment built around the
official `postgres` Docker image plus pgAdmin. See
[`docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md`](docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md)
for the full design rationale, [`AGENTS.md`](AGENTS.md) if you're an AI
coding agent working in this repo, and [`CHANGELOG.md`](CHANGELOG.md) for
notable changes.

The base `docker-compose.yaml` publishes no host ports — services are reachable
only inside the project's Docker network and via `docker compose exec`.
External access (Traefik) lives in `docker-compose.override.yaml`, which
`docker compose` merges automatically and which requires an external
Traefik network (`TRAEFIK_NETWORK` in `.env`, default `traefik_traefik`).
Without Traefik, pass `-f docker-compose.yaml`.

## Quick start

```bash
cp .env.example .env
# set PGADMIN_BASICAUTH_USERS in .env (see the comment there)
docker compose up -d
```

Then either:

- `docker compose exec postgres psql -U postgres` for a psql shell, or
- adjust `docker-compose.override.yaml` (hostname) to
  reach pgAdmin externally via Traefik.

## Defaults

`.env.example` ships deliberate, well-known dev defaults:

```
POSTGRES_USER=postgres
POSTGRES_PASSWORD=postgres
POSTGRES_DB=postgres

PGADMIN_DEFAULT_EMAIL=admin@local.dev
PGADMIN_DEFAULT_PASSWORD=pgadmin

# External Traefik network joined by docker-compose.override.yaml.
# TRAEFIK_NETWORK=traefik_traefik

# Basic auth in front of pgAdmin, required by docker-compose.override.yaml.
# The value below is a placeholder that no password matches. Generate your own:
#   docker run --rm -it httpd:2.4-alpine htpasswd -nB -C 12 admin
# Keep the single quotes so the `$` characters in the hash stay literal.
PGADMIN_BASICAUTH_USERS='admin:replace-with-htpasswd-hash'
```

If you change `POSTGRES_USER` or `POSTGRES_DB`, also update
`pgadmin/servers.json` to match — pgAdmin's pre-seeded connection uses
those values.

## Operations

| Action | Command |
| --- | --- |
| First-time setup | `cp .env.example .env`, set `PGADMIN_BASICAUTH_USERS`, then `docker compose up -d` |
| Start | `docker compose up -d` |
| Stop (keep data) | `docker compose down` |
| Stop + wipe data | `docker compose down -v` |
| Logs (postgres) | `docker compose logs -f postgres` |
| psql shell | `docker compose exec postgres psql -U postgres` |
| One-shot query | `docker compose exec postgres psql -U postgres -c "SELECT 1;"` |
| Status / health | `docker compose ps` |
| Pull newer images | `docker compose pull && docker compose up -d` |
| Reset (clean DB) | `docker compose down -v && docker compose up -d` |

### Access paths

| From | Route |
| --- | --- |
| Inside the compose network | `postgres:5432`, `pgadmin:80` (service-DNS names) |
| Host shell | `docker compose exec postgres psql ...` |
| External (HTTPS) | only when override applied: `https://pgadmin.<your-domain>` (any `pgadmin.*` host) |

The host has no published port to postgres by default. That is intentional.

## Troubleshooting

- **pgAdmin "unable to connect" / 404** — `docker compose ps` should show
  postgres `(healthy)`. If you changed `POSTGRES_USER` or `POSTGRES_DB` in
  `.env`, update `pgadmin/servers.json` to match.
- **pgAdmin via Traefik: 404 / no route** — check the container is on the
  Traefik network (`docker network inspect traefik_traefik`); set
  `TRAEFIK_NETWORK` in `.env` if yours has a different name.
- **First pgAdmin start is slow** — pgadmin4 takes 20–40s to initialize. The
  healthcheck-gated `depends_on` is on postgres, not pgAdmin itself.
- **`detect-secrets` flags my `.env`** — `.env` is gitignored; if you copied
  it into a tracked file, that's the real issue. The `.env.example` defaults
  are already in `.secrets.baseline`.
- **postgres container exits with `Error: in 18+, ...`** — PostgreSQL 18
  changed its data directory layout and refuses to start if a volume is
  mounted at the old `/var/lib/postgresql/data` path. This repo already
  mounts at `/var/lib/postgresql` to avoid it; if you see this error you're
  likely running a modified `docker-compose.yaml` or a stale image. See
  docker-library/postgres#1259.

## Development

```bash
pip install pre-commit detect-secrets    # one-time
pre-commit install                        # installs git hooks
pre-commit run --all-files                # run everything against the working tree
scripts/smoke.sh                          # live smoke
```
