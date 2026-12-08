#!/usr/bin/env bash
# Development helper: databases, migrations and the API server.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PGHOST="${PGHOST:-/tmp}"

need() { command -v "$1" >/dev/null || { echo "Missing $1 — install it first (see docs/DEVELOPMENT.md)"; exit 1; }; }

case "${1:-api}" in
  db|setup)
    need psql; need redis-cli
    pg_isready -h "$PGHOST" >/dev/null || { echo "PostgreSQL isn't running (brew services start postgresql@17)"; exit 1; }
    redis-cli ping >/dev/null || { echo "Redis isn't running (brew services start redis)"; exit 1; }
    for db in triplune triplune_test; do
      psql -h "$PGHOST" -d postgres -tc "select 1 from pg_database where datname='$db'" | grep -q 1 || createdb -h "$PGHOST" "$db"
    done
    [ -f "$ROOT/backend/.env" ] || { cp "$ROOT/backend/.env.example" "$ROOT/backend/.env"; echo "Created backend/.env from the example — fill in secrets."; }
    (cd "$ROOT/backend" && uv run alembic upgrade head)
    echo "Databases ready."
    ;;
  api)
    cd "$ROOT/backend"
    exec uv run uvicorn app.main:app --host "${HOST:-0.0.0.0}" --port "${PORT:-8000}" --reload
    ;;
  *)
    echo "usage: scripts/dev.sh [setup|db|api]"; exit 1 ;;
esac
