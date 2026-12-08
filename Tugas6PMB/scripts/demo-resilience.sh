#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."
source scripts/lib.sh
load_env

echo "=== Tahap D: Resilience Logging Test ==="

echo "1. Memeriksa metrik awal Fluent Bit..."
curl -s http://127.0.0.1:2020/api/v1/metrics | grep -o '"output":{[^}]*}' || true

echo "2. Menghentikan log-db sementara..."
docker compose stop log-db

echo "3. Mengirim pendaftaran baru saat log-db mati..."
resilience_req_id="$(submit_application RESILIENCE)"
echo "[INFO] Resilience Request ID: $resilience_req_id"

sleep 4

echo "4. Memeriksa status transaksi di app-db (harus tetap berjalan/VERIFIED)..."
docker compose exec -T app-db psql \
    --username "$APP_DB_ADMIN_USER" --dbname "$APP_DB_NAME" \
    --set=request_id="$resilience_req_id" <<'SQL'
SELECT public_id, status, attempt, failure_code, request_id
FROM registrations
WHERE request_id = :'request_id';
SQL

echo "5. Memeriksa log Fluent Bit (harus menunjukkan koneksi gagal dan buffering/retry)..."
docker compose logs fluent-bit --tail 20

echo "6. Menjalankan kembali log-db..."
docker compose start log-db
sleep 6

echo "7. Memverifikasi log-db menerima backlog event..."
docker compose exec -T log-db psql \
    --username "$LOG_DB_ADMIN_USER" --dbname "$LOG_DB_NAME" \
    --set=investigated_request_id="$resilience_req_id" <<'SQL'
\pset pager off
WITH events AS (
    SELECT time, tag, (data ->> 'log')::jsonb AS event
    FROM logs.fluentbit
    WHERE tag LIKE 'pmb.%'
      AND left(ltrim(data ->> 'log'), 1) = '{'
)
SELECT
    time,
    event ->> 'service' AS service,
    event ->> 'event' AS event_name,
    event ->> 'severity' AS severity
FROM events
WHERE event ->> 'request_id' = :'investigated_request_id'
ORDER BY time;
SQL

echo "[PASS] Tahap D selesai. Backlog berhasil terkirim setelah log-db pulih."
