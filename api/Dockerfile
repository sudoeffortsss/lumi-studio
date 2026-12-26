# Build from the repository root: docker build -f api/Dockerfile .
FROM python:3.11-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONPATH=/app

WORKDIR /app

# requirements.lock.txt, not requirements.txt.
#
# requirements.txt declares lower bounds only (fastapi>=0.109.0), so every
# build resolved its own versions and nothing recorded what won. Between what
# that file asked for and what actually installed on 2026-09-15, google-genai
# had crossed a major version and Pillow had crossed two, and there was no way
# to tell from the repo which versions production was running.
#
# The lock is generated inside this exact image, so what installs here is what
# was resolved and tested:
#   make lock
COPY api/requirements.lock.txt /app/api/requirements.lock.txt
RUN pip install --no-cache-dir -r api/requirements.lock.txt

COPY api /app/api

# Cloud Run injects PORT. 8080 is its documented default.
ENV PORT=8080
CMD exec uvicorn api.main:app --host 0.0.0.0 --port ${PORT}
