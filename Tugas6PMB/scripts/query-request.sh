#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")/.."
source scripts/lib.sh
load_env

req_id="${1:-REQ-605e319b7ba846dd9d29974305cd5632}"

echo "=== Investigasi Request ID: $req_id ==="
docker compose exec -T log-db psql \
    --username "$LOG_DB_ADMIN_USER" --dbname "$LOG_DB_NAME" \
    --set=investigated_request_id="$req_id" <<'SQL'
\pset pager off
\timing on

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
    event ->> 'severity' AS severity,
    event ->> 'attempt' AS attempt,
    event ->> 'status' AS status,
    event ->> 'error_code' AS error_code
FROM events
WHERE event ->> 'request_id' = :'investigated_request_id'
ORDER BY time;
SQL
