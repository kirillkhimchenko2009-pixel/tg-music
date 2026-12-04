#!/bin/bash
# Botkeep: бот (polling Telegram) + воркер скачиваний в одном сервисе.
# Старт-команда в панели:  bash deploy/botkeep/run_all.sh
#
# Требуемые env (панель → Environment):
#   BOT_TOKEN     — токен бота
#   DATABASE_URL  — строка Neon (prod-база)
#   WEBAPP_URL    — https://tg-music-0en5.onrender.com/v2/
# MEDIA_ROLE/MEDIA_WORKER_NAME/MEDIA_POLL_SEC скрипт выставляет сам.
set -u
cd "$(dirname "$0")/../.."

export PYTHONUNBUFFERED=1
export PYTHONIOENCODING=utf-8
export MEDIA_ROLE=app
export MEDIA_WORKER_NAME=botkeep
export MEDIA_POLL_SEC=3

# Health-сервер: панель ждёт открытый порт как признак «онлайн»
# (SERVER_PORT задаёт панель; 7860 — запасной вариант).
python - <<'PY' &
import http.server, os
h = http.server.BaseHTTPRequestHandler
class H(h):
    def do_GET(self):
        self.send_response(200); self.end_headers()
        self.wfile.write(b'{"ok":true,"service":"vibe-botkeep"}')
    def log_message(self, *a): pass
srv = http.server.HTTPServer(('0.0.0.0', int(os.environ.get('SERVER_PORT', 7860))), H)
srv.serve_forever()
PY
HEALTH_PID=$!

# Зависимости: ставим один раз (маркер в data/) — последующие старты мгновенные.
if ! python -c "import aiogram" 2>/dev/null; then
  echo "[botkeep] ставим зависимости (requirements.txt)..."
  pip install --no-cache-dir -r requirements.txt || \
    pip install --no-cache-dir --break-system-packages -r requirements.txt
  touch data/.deps_ok
fi

stop_all() {
  echo "[botkeep] SIGTERM — глушим процессы"
  [ -n "${BOT_PID:-}" ] && kill "$BOT_PID" 2>/dev/null
  [ -n "${WRK_PID:-}" ] && kill "$WRK_PID" 2>/dev/null
  [ -n "${HEALTH_PID:-}" ] && kill "$HEALTH_PID" 2>/dev/null
  exit 0
}
trap stop_all TERM INT

# БОТ: polling Telegram (единственный поллер токена — здесь, не на Render/HF).
(
  set +e
  while true; do
    python run_bot.py
    code=$?
    echo "[botkeep] бот завершился (code=$code), перезапуск через 10 с"
    sleep 10
  done
) &
BOT_PID=$!

# ВОРКЕР: скачивания из очереди Neon (poll → claim → скачать → отправить в чат).
(
  set +e
  while true; do
    python run_worker.py
    code=$?
    echo "[botkeep] воркер завершился (code=$code), перезапуск через 15 с"
    sleep 15
  done
) &
WRK_PID=$!

echo "[botkeep] бот (pid=$BOT_PID) + воркер (pid=$WRK_PID) запущены"
wait -n "$BOT_PID" "$WRK_PID" 2>/dev/null || wait "$BOT_PID"
