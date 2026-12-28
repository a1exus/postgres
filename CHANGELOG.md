# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `docker-compose.yaml` — `postgres` + `pgadmin` services on a private
  `postgres_postgres` bridge network, no host ports published by
  default.
- `docker-compose.override.yaml` — Traefik integration, auto-merged by
  `docker compose` (HTTP routing, basic auth, TLS) for exposing pgAdmin
  externally. Joins the external network named by `TRAEFIK_NETWORK` in
  `.env`, default `traefik_traefik`.
- `.env.example` — dev-default credentials for postgres and pgAdmin.
- `pgadmin/servers.json` — pre-seeds pgAdmin with the postgres connection.
- `scripts/smoke.sh` — end-to-end smoke test: validates compose config,
  brings the stack up, waits for postgres to report healthy, runs a
  `psql` query, and pings pgAdmin.
- Local validation tooling: `.pre-commit-config.yaml`, `.yamllint.yaml`,
  `.secrets.baseline`, `.editorconfig`, `.gitattributes`.
- `README.md` — quick start, defaults, operations reference, and
  troubleshooting.
- `AGENTS.md` — instructions and known gotchas for AI coding agents
  working in this repo.
- Design spec:
  [`docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md`](docs/superpowers/specs/2026-05-28-postgres-dev-env-design.md).

### Fixed

- `docker-compose.override.yaml` no longer ships a basic-auth hash for a known
  password; it requires `PGADMIN_BASICAUTH_USERS` from `.env`.
- `postgres` volume mounted at `/var/lib/postgresql` instead of
  `/var/lib/postgresql/data` — PostgreSQL 18 (now resolved by
  `postgres:latest`) refuses to start when a volume is mounted at the old
  path, even when empty (docker-library/postgres#1259).
- `.env.example` default `PGADMIN_DEFAULT_PASSWORD` changed from `admin` to
  `pgadmin` — pgAdmin rejects passwords shorter than 6 characters in server
  mode, so the override's login could never succeed.
- `scripts/smoke.sh` uses `wget` instead of `curl` to probe pgAdmin — the
  `dpage/pgadmin4` image doesn't ship `curl`.
- `scripts/smoke.sh` retries the pgAdmin ping for up to 40s instead of
  probing immediately after `docker compose up -d` — pgAdmin has no
  healthcheck of its own and is slow to start listening.
