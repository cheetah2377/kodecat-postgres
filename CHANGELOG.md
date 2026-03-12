# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- PostgreSQL 16 with PostGIS, PgBouncer, replication, PITR, 24 management scripts

### Fixed

- CI secret scanner now exits with non-zero on detected secrets
- CI secret scanner excludes angle-bracket placeholder values from false positives
- Backup scheduler grace period: first backup runs 5 min after start (not delayed by full interval)
- `initdb/03-app-user.sh`: GRANT uses `sql_ident` for database name (prevents SQL injection)
- All 11 scripts: bare positional parameters (`$2`, `$3`, `$4`) use `${N:-}` defaults under `set -eu`
- `health.sh` and `dashboard.sh`: bare `$1` crashes fixed with `${1:-}` defaults
- S3 credentials passed via rclone env vars instead of CLI flags (hidden from `ps`)
- CDC schema.table splitting uses proper `sql_ident` for both parts
- Replica compose uses `sh` instead of `bash` (Alpine compatibility)
- Tests use `sh -n` instead of `bash -n` and `grep -oE` instead of `grep -oP` (POSIX compliance)

### Changed

- CLAUDE.md fully updated with all security, architecture, and operational details
- SSL setup uses RSA-4096 with SANs (DNS:postgres, DNS:localhost, IP:127.0.0.1)
- Entrypoint wrapper uses `set -eu` with non-fatal warnings for SSL/PITR setup
- PgBouncer configured with `AUTH_DBNAME=postgres` across all compose files
- Init scripts warn loudly when using insecure default passwords
- `docker-compose.build.yml` synced with prod (all 3 services)
- hadolint CI step set to `continue-on-error: false`
