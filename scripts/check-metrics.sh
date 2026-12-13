#!/usr/bin/env bash
# Checks the optional metrics profile (`make metrics`) against a running stack:
#   - starting it left the app nodes alone (EXPECTED_NODES, optional)
#   - Prometheus scrapes the nginx exporter and every app node
#   - farm traffic shows up per node in farm_requests_total
#   - Grafana is up, its Prometheus datasource works and the dashboard is provisioned
set -euo pipefail

cd "$(dirname "$0")/.."
if [ -f .env ]; then
    set -a
    # shellcheck source=/dev/null
    . ./.env
    set +a
fi

BASE="${SITE_URL:-https://localhost}"
PROM="http://localhost:${PROMETHEUS_PORT:-9090}"
GRAFANA="http://localhost:${GRAFANA_PORT:-3000}"
COMPOSE="${COMPOSE:-docker compose}"

fail=0
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        printf '  ok    %s (%s)\n' "$1" "$3"
    else
        printf '  FAIL  %s: expected %s, got %s\n' "$1" "$2" "$3"
        fail=1
    fi
}
# query <promql> -> first value, or "none"
query() {
    curl -fsS --max-time 10 --get "$PROM/api/v1/query" --data-urlencode "query=$1" 2>/dev/null \
        | jq -r '.data.result[0].value[1] // "none"' 2>/dev/null || echo none
}
# wait_for <promql> <expected>: up to 60 s, for targets and rates to settle
wait_for() {
    local value=none
    for _ in $(seq 30); do
        value="$(query "$1")"
        [ "$value" = "$2" ] && break
        sleep 2
    done
    echo "$value"
}

nodes="$($COMPOSE ps -q app | wc -l | tr -d ' ')"
echo "==> Metrics check (${nodes} app nodes)"
if [ -n "${EXPECTED_NODES:-}" ]; then
    check "app nodes still running" "$EXPECTED_NODES" "$nodes"
fi

check "Prometheus ready" 200 \
    "$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$PROM/-/ready" || echo 000)"
check "nginx exporter scraped"      1 "$(wait_for 'up{job="lb"}' 1)"
check "nginx reachable by exporter" 1 "$(wait_for 'nginx_up' 1)"
check "app nodes scraped and up" "$nodes" "$(wait_for 'count(up{job="app"} == 1)' "$nodes")"

# Every node should report the traffic it served.
for _ in $(seq $((nodes * 10))); do
    curl -ksS -o /dev/null --max-time 10 "$BASE/farm/whoami.php"
done
check "every node reports served requests" "$nodes" \
    "$(wait_for 'count(sum by (node) (increase(farm_requests_total{code="200"}[1m])) > 0)' "$nodes")"

check "Grafana healthy" ok \
    "$(curl -fsS --max-time 10 "$GRAFANA/api/health" 2>/dev/null | jq -r '.database' 2>/dev/null || echo none)"
check "Grafana datasource reaches Prometheus" OK \
    "$(curl -fsS --max-time 10 "$GRAFANA/api/datasources/uid/prometheus/health" 2>/dev/null \
        | jq -r '.status' 2>/dev/null || echo none)"
check "Web farm dashboard provisioned" "Web farm" \
    "$(curl -fsS --max-time 10 "$GRAFANA/api/dashboards/uid/webfarm-lab" 2>/dev/null \
        | jq -r '.dashboard.title' 2>/dev/null || echo none)"

if [ "$fail" -ne 0 ]; then
    echo "==> Metrics check FAILED"
    exit 1
fi
echo "==> All metrics checks passed"
