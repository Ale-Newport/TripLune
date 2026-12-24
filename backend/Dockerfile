# TripLune API and worker image (same image; the command differs). Built by Render from render.yaml.
FROM python:3.12-slim AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
COPY --from=ghcr.io/astral-sh/uv:0.9 /uv /usr/local/bin/uv
WORKDIR /app
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-install-project
COPY . .
RUN uv sync --locked --no-dev && useradd --create-home --uid 10001 triplune && chown -R triplune /app
USER triplune
ENV PATH="/app/.venv/bin:$PATH" TRIPLUNE_ENV=production PORT=8000
EXPOSE 8000
# Migrations run in Render's preDeployCommand (render.yaml), not at container start.
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT} --proxy-headers --forwarded-allow-ips='*'"]
