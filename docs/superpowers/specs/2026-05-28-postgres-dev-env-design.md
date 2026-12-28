# PostgreSQL Local Dev Environment — Design

**Status:** Approved
**Date:** 2026-05-28

## Goal

A standalone, reusable PostgreSQL development environment built around the
official `postgres` Docker image plus pgAdmin, with a clean separation between
deployment-agnostic service definitions and per-machine integration (e.g.
fronting via Traefik).

## Non-goals

- Tying this repo to a specific application's schema or migrations
- Production deployment patterns (HA, replication, backups, secret stores)
- Custom postgres image builds (extensions, baked-in config)
- CI pipelines — validation runs locally via pre-commit hooks

## Architecture

Two services on a project-private Docker bridge network:

```
┌────────────────── postgres_postgres (bridge) ──────────────────┐
│                                                                │
│  ┌───────────────┐                ┌──────────────────────────┐ │
│  │  postgres     │ ◄── 5432 ───── │  pgadmin                 │ │
│  │  (postgres:   │   (in-network) │  (dpage/pgadmin4:latest) │ │
│  │   latest)     │                │                          │ │
│  │  vol: pgdata  │                │  vol: pgadmin_data       │ │
│  └───────────────┘                │  mount: servers.json:ro  │ │
│                                   └──────────────────────────┘ │
└────────────────────────────────────────────────────────────────┘
                                            ▲
                                            │ optional, via override
                                            │ (joins external `traefik` network
                                            │  with HTTP routing labels)
```

The base `docker-compose.yaml` declares only `expose:` — no host port bindings.
Out of the box services are reachable only inside the project network and
via `docker compose exec`. External access (host port, Traefik) lives in
the committed `docker-compose.override.yaml`, which Docker Compose auto-merges.
Pass `-f docker-compose.yaml` to run the base stack alone.

### Why this shape

- **Override for deployment concerns** keeps the base file portable: it
  works identically on a laptop with Traefik, a laptop without, a CI sandbox,
  or a remote dev host. No conditionals, no per-host edits to tracked files.
- **No host ports in the base** prevents collisions on machines already
  running postgres on 5432 and forces a deliberate choice about how the
  service is exposed.
- **Own named network** (`postgres_postgres`) gives the project a
  predictable, addressable network for the override to extend (joining a
  second `traefik` network) without confusing Compose's network resolution.

## File layout

```
postgres/
├── docker-compose.yaml                    # canonical service definitions
├── docker-compose.override.yaml           # Traefik integration (auto-merged)
├── .env.example                           # env var template
├── .gitignore                             # ignores .env
├── .pre-commit-config.yaml                # hook definitions
├── .yamllint.yaml                         # yamllint config
├── .editorconfig                          # editor consistency
├── .gitattributes                         # LF line endings
├── .secrets.baseline                      # detect-secrets allowlist for .env.example
├── pgadmin/
│   └── servers.json                       # pre-seeds pgAdmin connection
├── scripts/
│   └── smoke.sh                           # end-to-end smoke test
├── README.md                              # usage, defaults, troubleshooting
├── LICENSE                                # existing (MIT)
└── docs/superpowers/specs/
    └── 2026-05-28-postgres-dev-env-design.md   # this file
```

## Components

### `docker-compose.yaml`

```yaml
name: postgres-dev

services:
  postgres:
    image: postgres:latest
    container_name: postgres
    environment:
      POSTGRES_USER: ${POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: ${POSTGRES_DB}
    expose:
      - "5432"
    volumes:
      - pgdata:/var/lib/postgresql
    shm_size: 256mb
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U $${POSTGRES_USER} -d $${POSTGRES_DB}"]
      interval: 5s
      timeout: 5s
      retries: 10
      start_period: 10s
    restart: unless-stopped
    networks:
      - internal
    logging:
      driver: json-file
      options: { max-size: "10m", max-file: "3" }

  pgadmin:
    image: dpage/pgadmin4:latest
    container_name: pgadmin
    environment:
      PGADMIN_DEFAULT_EMAIL: ${PGADMIN_DEFAULT_EMAIL}
      PGADMIN_DEFAULT_PASSWORD: ${PGADMIN_DEFAULT_PASSWORD}
      PGADMIN_CONFIG_SERVER_MODE: "False"
      PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "False"  # pragma: allowlist secret
    expose:
      - "80"
    volumes:
      - pgadmin_data:/var/lib/pgadmin
      - ./pgadmin/servers.json:/pgadmin4/servers.json:ro
    depends_on:
      postgres: { condition: service_healthy }
    restart: unless-stopped
    networks:
      - internal
    logging:
      driver: json-file
      options: { max-size: "10m", max-file: "3" }

networks:
  internal:
    name: postgres_postgres
    driver: bridge

volumes:
  pgdata:
  pgadmin_data:
```

**Rationale:**

- `name: postgres-dev` — fixes the project name so volumes and networks have
  predictable, repo-independent names.
- `container_name:` set explicitly so `docker exec postgres ...` always works.
  Trade-off: services can't be scaled. Acceptable for a single-instance dev env.
- `shm_size: 256mb` — postgres uses `/dev/shm` for parallel workers; Docker's
  default 64MB triggers warnings under any non-trivial load.
- Volume mounted at `/var/lib/postgresql` (not `.../data`) — PostgreSQL 18
  changed `PGDATA` to a major-version-specific subdirectory
  (`/var/lib/postgresql/18/docker`) and its entrypoint refuses to start if
  it finds a mount at the old `.../data` path, even empty, treating it as
  an unmanaged-upgrade hazard (docker-library/postgres#1259). Mounting the
  parent directory lets the entrypoint manage the version subdirectory
  itself and keeps `postgres:latest` un-pinned across major versions.
- `pg_isready` healthcheck with `start_period: 10s` so `depends_on: condition:
  service_healthy` for pgAdmin actually waits for an accepting DB.
- `$${VAR}` in the healthcheck — escaped so Compose doesn't interpolate at
  parse time; the shell inside the container expands it from the postgres
  service's own environment.
- pgAdmin `SERVER_MODE: False` — desktop / single-user mode, no login wall.
  The override flips this to `True` when exposing pgAdmin publicly.
- `servers.json` mounted read-only — pre-seeds the postgres connection so the
  user opens pgAdmin and the server is already there.
- `expose:` is documentation only (Docker network connectivity doesn't depend
  on it) but communicates intent and is the canonical Compose-Spec way to
  declare an internal port.
- Logging caps prevent the JSON log driver from quietly filling disk over
  long-running dev sessions.
- `restart: unless-stopped` survives Docker Desktop restarts; `docker compose
  down` still stops services cleanly.

### `.env.example`

```bash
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

These are deliberate, well-known dev defaults — listed in `.secrets.baseline`
so `detect-secrets` doesn't flag them.

If the user changes `POSTGRES_USER` or `POSTGRES_DB`, they must also update
`pgadmin/servers.json` to match. README calls this out explicitly.

### `pgadmin/servers.json`

```json
{
  "Servers": {
    "1": {
      "Name": "Local Postgres",
      "Group": "Servers",
      "Host": "postgres",
      "Port": 5432,
      "MaintenanceDB": "postgres",
      "Username": "postgres",
      "SSLMode": "prefer"
    }
  }
}
```

`Host` is the service name `postgres`, resolved by Docker DNS over the
internal network. Port is the in-container 5432, not a host port.

### `docker-compose.override.yaml` (Traefik integration)

```yaml
# Auto-merged over docker-compose.yaml by `docker compose`; adjust hostnames/credentials.
# Requires an external Traefik network: $TRAEFIK_NETWORK from .env, default `traefik_traefik`.
# Use `-f docker-compose.yaml` to run without it.
# Joins services to an existing Traefik proxy network and registers HTTP
# routes. Assumes Traefik static config provides:
#   * websecure entrypoint on :443 with TLS enabled
#   * HTTP-to-HTTPS redirect at the `web` entrypoint level (not repeated here)
#   * A certresolver named `letsencrypt` (rename below if yours differs)

networks:
  traefik:
    external: true
    name: ${TRAEFIK_NETWORK:-traefik_traefik}  # set TRAEFIK_NETWORK in .env to change
  # Optional hardening: cut the backend off from the public internet.
  # internal:
  #   internal: true

services:
  pgadmin:
    environment:
      # In multi-user / public-exposure mode, force pgAdmin's own login.
      # Overrides the base file's SERVER_MODE=False.
      PGADMIN_CONFIG_SERVER_MODE: "True"
      PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "True"  # pragma: allowlist secret
    networks:
      - internal
      - traefik
    labels:
      - "traefik.enable=true"
      - "traefik.docker.network=${TRAEFIK_NETWORK:-traefik_traefik}"
      - "traefik.http.routers.pgadmin.rule=HostRegexp(`^pgadmin\\..+$$`)"
      - "traefik.http.routers.pgadmin.entrypoints=websecure"
      - "traefik.http.routers.pgadmin.tls=true"
      - "traefik.http.routers.pgadmin.tls.certresolver=letsencrypt"
      - "traefik.http.services.pgadmin.loadbalancer.server.port=80"
      # Belt-and-braces auth in front of pgAdmin. The user:hash pair comes
      # from PGADMIN_BASICAUTH_USERS in .env; see .env.example.
      - "traefik.http.routers.pgadmin.middlewares=pgadmin-auth@docker"
      - "traefik.http.middlewares.pgadmin-auth.basicauth.users=${PGADMIN_BASICAUTH_USERS:?set PGADMIN_BASICAUTH_USERS in .env}"
      # Alternative / additional: IP allowlist (uncomment to use)
      # - "traefik.http.middlewares.pgadmin-ipallow.ipallowlist.sourcerange=10.0.0.0/8,192.168.0.0/16"
      # - "traefik.http.routers.pgadmin.middlewares=pgadmin-ipallow@docker,pgadmin-auth@docker"

  # Optional: expose postgres via Traefik's TCP entrypoint.
  # Requires Traefik static config: a TCP entrypoint (e.g. `postgres` on :5432).
  # postgres:
  #   networks:
  #     - internal
  #     - traefik
  #   labels:
  #     - "traefik.enable=true"
  #     - "traefik.docker.network=${TRAEFIK_NETWORK:-traefik_traefik}"
  #     - "traefik.tcp.routers.postgres.rule=HostSNI(`*`)"
  #     - "traefik.tcp.routers.postgres.entrypoints=postgres"
  #     - "traefik.tcp.routers.postgres.tls=false"
  #     - "traefik.tcp.services.postgres.loadbalancer.server.port=5432"
```

**Key decisions:**

- `PGADMIN_CONFIG_SERVER_MODE: "True"` here overrides the base file's `False`.
  Compose merges environment maps; the override wins. Public exposure without
  pgAdmin's own login would be a security gap.
- `$$` escapes in the bcrypt hash — Compose performs `$VAR` interpolation,
  and bcrypt hashes contain literal `$`; doubling them keeps the hash literal.
- `pgadmin-auth@docker` — the `@docker` provider suffix is the explicit form
  Traefik recommends when middlewares come from Docker labels.
- HTTP→HTTPS redirect deliberately not defined per-router; that belongs in
  Traefik's static config at the entrypoint level, where it applies to all
  services uniformly.
- Postgres-over-Traefik block stays commented because it requires matching
  Traefik static config (a TCP entrypoint) the user may not have.

### `.gitignore`

```
.env
```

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

## Troubleshooting (README)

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

## Validation

No CI runner — validation is local. Five files plus a smoke script.

### `.pre-commit-config.yaml`

```yaml
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v5.0.0
    hooks:
      - id: check-yaml
      - id: end-of-file-fixer
      - id: trailing-whitespace
      - id: check-merge-conflict
      - id: check-added-large-files
      - id: detect-private-key

  - repo: https://github.com/adrienverge/yamllint
    rev: v1.35.1
    hooks:
      - id: yamllint
        args: [-c=.yamllint.yaml]

  - repo: https://github.com/Yelp/detect-secrets
    rev: v1.5.0
    hooks:
      - id: detect-secrets
        args: ["--baseline", ".secrets.baseline"]

  - repo: local
    hooks:
      - id: compose-config
        name: validate base docker-compose.yaml
        entry: docker compose --env-file .env.example -f docker-compose.yaml config -q
        language: system
        pass_filenames: false
        files: ^(docker-compose\.yaml|\.env\.example)$

      - id: compose-config-override
        name: validate compose with override
        entry: bash -c 'docker compose --env-file .env.example -f docker-compose.yaml -f docker-compose.override.yaml config -q'
        language: system
        pass_filenames: false
        files: ^(docker-compose\.yaml|docker-compose\.override\.yaml|\.env\.example)$
```

The two `compose-config` hooks validate base alone and base+override merged,
catching override-only typos that the base check would miss. Both use
`--env-file .env.example` so validation works on a fresh clone with no `.env`.

### `.yamllint.yaml`

```yaml
extends: default
rules:
  line-length:
    max: 120
    level: warning
  document-start: disable
  truthy:
    check-keys: false
  comments:
    min-spaces-from-content: 1
ignore: |
  .secrets.baseline
```

### `.editorconfig`

```ini
root = true

[*]
charset = utf-8
end_of_line = lf
insert_final_newline = true
trim_trailing_whitespace = true
indent_style = space
indent_size = 2

[*.md]
trim_trailing_whitespace = false

[Makefile]
indent_style = tab
```

### `.gitattributes`

```
* text=auto eol=lf
*.sh text eol=lf
*.yaml text eol=lf
*.yml text eol=lf
*.md text eol=lf
```

### `scripts/smoke.sh`

```bash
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
```

Idempotent, deterministic, exits non-zero on any failure. Uses `wget`
(not `curl`) for the pgAdmin ping check — the Alpine-based `dpage/pgadmin4`
image ships `wget`, not `curl`. The ping is retried for up to 40s since
pgAdmin has no healthcheck of its own and takes 20-40s to start listening
after its container reports "Started".

### Developer setup line (README)

```bash
pip install pre-commit detect-secrets    # one-time
pre-commit install                        # installs git hooks
pre-commit run --all-files                # run everything against the working tree
scripts/smoke.sh                          # live smoke
```

## Trade-offs accepted

| Decision | Trade-off accepted |
| --- | --- |
| `postgres:latest` | Silent breaking changes possible on `docker compose pull`; chosen over pinned major for simplicity per user preference. |
| `container_name:` set explicitly | Can't `docker compose up --scale` services; fine for a single-instance dev env, lets `docker exec postgres ...` work without lookups. |
| No host ports in base | Can't connect from host without override or `docker compose exec`; intentional, forces deliberate exposure. |
| pgAdmin `SERVER_MODE: False` in base | Anyone with network reach into the container hits an unauthenticated UI; safe in default local-only mode, the override flips it to `True` for public exposure. |
| Local pre-commit, no CI | If a contributor skips hooks, broken compose files can land. Acceptable for a small / personal dev-env repo. |

## Future, deliberately out of scope

- Switching to `postgres:17` (or pinned-by-digest) when reproducibility matters
  more than smoothness — one-line change in `.env` / override.
- `internal: true` on the backend network for production-style isolation.
- `POSTGRES_PASSWORD_FILE` + Docker secrets for production secret handling.
- Optional `initdb/` directory mounted at `/docker-entrypoint-initdb.d` (the
  override example sketches the mount).
