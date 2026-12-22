# Deployment: running TripLune without the Mac

Target: Render (API + worker, Frankfurt) · Neon Postgres · Upstash Redis (or Render Key Value) · Cloudflare R2 ·
Sentry/PostHog EU. Research and alternatives: [research/INFRA_AND_OPENAI.md](research/INFRA_AND_OPENAI.md).
Estimated cost: ~$55–95/month before real traffic ([PROVIDER_ACCESS_AND_COSTS.md](PROVIDER_ACCESS_AND_COSTS.md)).

**Status: prepared, not deployed.** Nothing has been created on any hosting account. The Docker image has not been
built locally (Docker Desktop was not running); Render builds it from `backend/Dockerfile`.

## What is in the repository

| File | Purpose |
|---|---|
| `backend/Dockerfile` | One image for API and worker (Python 3.12, uv, non-root user) |
| `render.yaml` | Blueprint: `triplune-api` (web, health check `/health`, migrations as pre-deploy) and `triplune-worker` (arq) |
| `backend/app/config.py` | Production refuses to start with the development JWT secret, no encryption keys, local document storage or a localhost database |

## Code changes made for hosting

- **Neon:** `TRIPLUNE_DATABASE_SSL=true` (TLS) and `TRIPLUNE_DATABASE_POOLED=true` (unique prepared-statement names,
  no statement cache) for the `-pooler` connection string.
- **Redis usage:** the arq worker polls every 5 s instead of 0.5 s (≈170k fewer commands a day idle); job event streams
  back off to one database query every 2 s while a job is quiet.
- **Documents:** S3-compatible storage (R2) with SigV4 signing, tested against AWS's published signature example;
  the bucket stays private and files are served only through the authorised API.

## Steps (you)

Shortcut: `scripts/setup_keys.sh --cloud` walks through steps 1–5 and checks each value (database connection,
Redis PING, an R2 upload/download/delete, `/health`). Values go to `backend/.env.production` (git-ignored).

1. **Neon** — create a project in `eu-central-1`, database `triplune`. Copy the **pooled** connection string and
   change the scheme to `postgresql+asyncpg://`.
2. **Redis** — Upstash database in `eu-central-1` (copy the `rediss://` URL), or add a Render Key Value instance.
3. **R2** — create a private bucket `triplune-documents` and an API token with Object Read & Write on that bucket.
   Note the endpoint `https://<account-id>.r2.cloudflarestorage.com`.
4. **Keys** — generate two secrets:
   ```bash
   python3 -c "import secrets; print(secrets.token_urlsafe(48))"
   ```
   ```bash
   cd backend && uv run python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
   ```
   The first is optional (Render generates `TRIPLUNE_JWT_SECRET`); the second is `TRIPLUNE_ENCRYPTION_KEYS`.
5. **Render** — New → Blueprint → select the GitHub repo → it reads `render.yaml`. Fill every variable marked
   `sync: false`: database URL, Redis URL, encryption keys, `TRIPLUNE_API_BASE_URL` (the service URL), R2 bucket,
   endpoint and keys, provider keys you have (Ignav, OpenAI, Duffel test), and `TRIPLUNE_STUDIO_HANDLES`.
6. **Deploy** — the pre-deploy step runs `alembic upgrade head`. Check `https://<service>/health` (`/docs` is off
   when `TRIPLUNE_ENV=production`).
7. **App** — in the app: Profile → Connection & account → server URL = the Render URL. For TestFlight builds bake it
   in when archiving: `xcodebuild archive … TRIPLUNE_API_BASE_URL=https://<service>.onrender.com` (Release builds
   otherwise ship with no server URL; Debug uses `http://127.0.0.1:8000`). See [TESTFLIGHT.md](TESTFLIGHT.md).

## Operations

- **Migrations:** only through Alembic; CI checks that models match migrations and that the latest migration rolls
  back and re-applies.
- **Live provider tests:** GitHub → Actions → "Live provider tests" → Run (keys in the `live` environment).
- **Provider health and quotas:** the app's Profile → Developer Studio, or `GET /v1/studio/providers`.
- **Turning a provider off:** set `TRIPLUNE_DISABLED_PROVIDERS=ignav,xotelo` and redeploy (or restart).
- **Backups:** Neon point-in-time restore (7 days on Launch). R2 objects are not versioned by default; enable object
  versioning on the bucket if you want deleted documents recoverable.

## Not done

- No account was created and nothing was deployed.
- Sentry/PostHog SDKs are not wired yet (only recommended).
- Push notifications need the APNs key from the Apple Developer account.
