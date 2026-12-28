# AGENTS.md

Instructions for AI coding agents working in this repository.

## What this repo is

A standalone, reusable PostgreSQL local dev environment: `postgres` +
`pgAdmin` on a private Docker Compose network. No application code lives
here. Full rationale is in
[`docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md`](docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md) —
read it before changing `docker-compose.yaml` or the file layout; it documents
*why* each decision was made, not just what it is.

## Ground rules

- `docker-compose.yaml` is the canonical, deployment-agnostic service definition.
  It declares `expose:` only — never add host `ports:` to it. Host/Traefik
  exposure belongs in `docker-compose.override.yaml` (committed, auto-merged,
  requires the external network named by `TRAEFIK_NETWORK`, default
  `traefik_traefik`).
- Never commit `.env` — it is gitignored. Edit `.env.example` instead.
- Don't pin the `postgres` image tag without asking — `postgres:latest` is
  a deliberate, documented trade-off (see the design spec's trade-off
  table), not an oversight.
- `pgadmin/servers.json` hardcodes `Username: postgres`. If you change
  `POSTGRES_USER` or `POSTGRES_DB` in `.env.example`, update this file too.

## Known gotchas (found by running this, not in any doc upstream)

- **PostgreSQL 18 changed its data directory layout.** The `postgres`
  volume mounts at `/var/lib/postgresql` (the parent directory), *not*
  `/var/lib/postgresql/data`. Mounting at the old `.../data` path makes
  PG 18's entrypoint refuse to start — it treats any mount there as
  leftover state from an unmanaged major-version upgrade, even when empty.
  See docker-library/postgres#1259.
- **`dpage/pgadmin4` has no `curl`.** It's Alpine-based with `wget` only.
  Use `wget -qO-`, not `curl`, for anything exec'd inside that container.
- **pgAdmin has no healthcheck** and takes 20-40s to start listening after
  its container reports "Started" — `depends_on: condition: service_healthy`
  is wired to postgres, not pgAdmin. Any script that probes pgAdmin right
  after `docker compose up -d` needs its own retry loop.
- **pgAdmin reads `PGADMIN_DEFAULT_*` only on first start of an empty
  `pgadmin_data` volume.** A volume first initialised in desktop mode
  (base file only, `SERVER_MODE=False`) holds just `pgadmin4@pgadmin.org`;
  switching to the override later leaves no usable login. Wipe the volume
  or run `setup.py add-user` in the container. Passwords must be ≥6 chars.

## How to validate a change

No CI — validation is local and must be run before claiming a change works.

```bash
docker compose --env-file .env.example -f docker-compose.yaml config -q
docker compose --env-file .env.example -f docker-compose.yaml -f docker-compose.override.yaml config -q
uvx yamllint -c .yamllint.yaml .          # if pre-commit/yamllint aren't installed locally
scripts/smoke.sh                          # live end-to-end: brings the stack up, verifies postgres + pgadmin
```

`scripts/smoke.sh` is the source of truth for "does this actually work" —
prefer running it over eyeballing the compose file. It leaves the stack up;
`docker compose down -v` to tear down and wipe volumes between runs.

## Docs to keep in sync

Changing `docker-compose.yaml`, `scripts/smoke.sh`, or the file layout means
updating both the implementation and the matching snippet in
`docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md` — that spec
embeds literal copies of these files. Also add a `CHANGELOG.md` entry
under `[Unreleased]` (format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)).
