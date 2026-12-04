#!/bin/bash
# Starts everything for local testing in one go: the local Postgres, the database tables, the chatbot, the website and
# the Vue frontend. Open the frontend's address: the chat page (/chat) is Vue's, and it passes /admin/, /accounts/ and
# /api/ on to Django.
# Ctrl+C stops the website, the frontend and the chatbot together.
#
#   ./run-local.sh                                                     frontend on 5173, website on 8000, chatbot on 8090
#   FRONTEND_PORT=5273 WEBSITE_PORT=8100 CHATBOT_PORT=8190 ./run-local.sh  other ports
#
# It always uses the local docker database, never the RDS database or its secret. Make your own sign-in once with
#   DATABASE_URL=postgresql+psycopg://postgres:root@localhost:5432/transcript_archive DJANGO_DEBUG=1 uv run python manage.py createsuperuser
set -e
WEBSITE_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$WEBSITE_DIR")"
ARCHIVE_DIR="$(dirname "$PROJECT_DIR")/public_meeting_transcript_archive"
FRONTEND_DIR="$PROJECT_DIR/frontend"
WEBSITE_PORT="${WEBSITE_PORT:-8000}"
CHATBOT_PORT="${CHATBOT_PORT:-8090}"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"
# The docker Postgres from public_meeting_transcript_archive/docker-compose.yml
export DATABASE_URL="postgresql+psycopg://postgres:root@localhost:5432/transcript_archive"
export DJANGO_DEBUG=1
export CHATBOT_URL="http://127.0.0.1:${CHATBOT_PORT}/invocations"
export CHATBOT_RUNTIME_ARN=""
CHATBOT_LOG="$WEBSITE_DIR/chatbot.log"
FRONTEND_LOG="$WEBSITE_DIR/frontend.log"

port_in_use() {
    ss -ltn | grep -q ":$1 "
}

stop_all() {
    # The chatbot and the frontend each run in their own process group, so this stops them and everything they started
    if [ -n "$FRONTEND_GROUP" ]; then
        echo "Stopping the frontend"
        kill -- "-$FRONTEND_GROUP" 2>/dev/null || true
    fi
    if [ -n "$CHATBOT_GROUP" ]; then
        echo "Stopping the chatbot"
        kill -- "-$CHATBOT_GROUP" 2>/dev/null || true
    fi
}

if port_in_use "$WEBSITE_PORT"; then
    echo "Port $WEBSITE_PORT is already in use (a website still running?). Stop it, or set WEBSITE_PORT."
    exit 1
fi
if port_in_use "$FRONTEND_PORT"; then
    echo "Port $FRONTEND_PORT is already in use (a frontend still running?). Stop it, or set FRONTEND_PORT."
    exit 1
fi
if ! command -v npm >/dev/null; then
    echo "npm isn't installed; the frontend needs Node.js 22.18+ or 24.12+ (https://nodejs.org)."
    exit 1
fi
# The frontend's package.json engines: ^22.18.0 || >=24.12.0 (older versions only warn during npm ci, then Vite fails)
if ! node -e '
    const [major, minor] = process.versions.node.split(".").map(Number);
    process.exit((major === 22 && minor >= 18) || (major === 24 && minor >= 12) || major > 24 ? 0 : 1);
'; then
    echo "Node.js $(node --version) is too old for the frontend; it needs 22.18+ or 24.12+ (https://nodejs.org)."
    exit 1
fi
echo "Starting the local Postgres"
(cd "$ARCHIVE_DIR" && docker compose up -d --wait db)
echo "Bringing the archive's tables up to date"
(cd "$ARCHIVE_DIR" && .venv/bin/flask --app meeting_transcript.app db upgrade)
echo "Bringing Django's tables and the Clerks and Viewers groups up to date"
cd "$WEBSITE_DIR"
uv sync -q
uv run python manage.py migrate -v0
uv run python manage.py setup_groups
# Installs the frontend's packages the first time, and again whenever package-lock.json changes
if [ ! -d "$FRONTEND_DIR/node_modules" ] || [ "$FRONTEND_DIR/package-lock.json" -nt "$FRONTEND_DIR/node_modules/.package-lock.json" ]; then
    echo "Installing the frontend's packages"
    (cd "$FRONTEND_DIR" && npm ci --no-audit --no-fund)
fi
trap stop_all EXIT
if port_in_use "$CHATBOT_PORT"; then
    echo "Port $CHATBOT_PORT is already in use, so using the chatbot that's already there"
else
    echo "Starting the chatbot on port $CHATBOT_PORT (its output goes to chatbot.log)"
    setsid bash -c "cd '$PROJECT_DIR' && exec agentcore dev --runtime chatbot --port $CHATBOT_PORT" > "$CHATBOT_LOG" 2>&1 &
    CHATBOT_GROUP=$!
fi
echo "Starting the frontend on port $FRONTEND_PORT (its output goes to frontend.log)"
setsid bash -c "cd '$FRONTEND_DIR' && DJANGO_URL='http://127.0.0.1:$WEBSITE_PORT' exec npx vite --host 127.0.0.1 --port $FRONTEND_PORT --strictPort" > "$FRONTEND_LOG" 2>&1 &
FRONTEND_GROUP=$!
# Wait for Vite to come up, so a failed start is reported here instead of only in frontend.log
for _ in $(seq 1 30); do
    if port_in_use "$FRONTEND_PORT"; then
        break
    fi
    if ! kill -0 "$FRONTEND_GROUP" 2>/dev/null; then
        break
    fi
    sleep 0.5
done
if ! port_in_use "$FRONTEND_PORT"; then
    echo "The frontend didn't start. The end of frontend.log:"
    tail -n 20 "$FRONTEND_LOG"
    exit 1
fi
echo "Open http://127.0.0.1:$FRONTEND_PORT   (chatbot at /chat, admin at /admin/, API at /api/v1/)"
echo "The website itself is on http://127.0.0.1:$WEBSITE_PORT (chatbot endpoints at /api/chat/); the chat page and"
echo "signing in only work through the frontend's address."
uv run python manage.py runserver "127.0.0.1:$WEBSITE_PORT"
