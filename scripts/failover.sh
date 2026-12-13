#!/usr/bin/env bash
# Failover checks against a running stack (3 or more nodes):
#   - kill a node: every request still answers 200. Repeated KILLS times, because the
#     failure it guards against is a race (see @farm_retry in lb/templates/lab.conf.template)
#   - drain a node: every request answers 200 and none comes from the drained node
#   - undrain it: the node serves traffic again
set -euo pipefail

cd "$(dirname "$0")/.."
if [ -f .env ]; then
    set -a
    # shellcheck source=/dev/null
    . ./.env
    set +a
fi

BASE="${SITE_URL:-https://localhost}"
COMPOSE="${COMPOSE:-docker compose}"
NODE="${NODE:-2}"           # index of the node to kill and drain
KILLS="${KILLS:-3}"
REQUESTS="${REQUESTS:-20}"  # requests per phase

node="$($COMPOSE ps --all --format '{{.Name}}' app | grep -E -- "-app-${NODE}\$" || true)"
if [ -z "$node" ]; then
    echo "failover: no app node #${NODE} (is the stack running? try: make up)" >&2
    exit 1
fi
nodes="$($COMPOSE ps -q app | wc -l)"
if [ "$nodes" -lt 3 ]; then
    echo "failover: needs at least 3 nodes, found ${nodes} (try: make scale N=3)" >&2
    exit 1
fi

fail=0
ok()   { printf '  ok    %s\n' "$1"; }
bad()  { printf '  FAIL  %s\n' "$1"; fail=1; }

# probe -> "<status> <backend> <retried>" for one request through the balancer
probe() {
    curl -ksS -D - -o /dev/null --max-time 10 "$BASE/farm/whoami.php" 2>/dev/null \
        | tr -d '\r' \
        | awk 'NR == 1 { code = $2 }
               tolower($1) == "x-backend:" { backend = $2 }
               tolower($1) == "x-farm-retry:" { retried = "retried" }
               END { print (code ? code : "000"), (backend ? backend : "-"), (retried ? retried : "-") }'
}

# burst <label>: REQUESTS sequential requests; sets non200, hits_on_node, retries
burst() {
    non200=0 hits_on_node=0 retries=0
    local code backend retried codes=""
    for _ in $(seq "$REQUESTS"); do
        read -r code backend retried < <(probe)
        codes+="$code "
        [ "$code" = 200 ] || non200=$((non200 + 1))
        [ "$backend" = "$node" ] && hits_on_node=$((hits_on_node + 1))
        [ "$retried" = retried ] && retries=$((retries + 1))
    done
    printf '    %s: %s\n' "$1" "$codes"
}

# wait_back: until the node answers through the balancer again (nginx re-resolves every
# 5 s and retries a failed node after fail_timeout, 5 s)
wait_back() {
    for _ in $(seq 60); do
        read -r code backend _ < <(probe)
        [ "$code" = 200 ] && [ "$backend" = "$node" ] && return 0
        sleep 0.5
    done
    return 1
}

restore() {
    docker start "$node" >/dev/null 2>&1 || true
    $COMPOSE exec -T --index "$NODE" app rm -f /tmp/drain >/dev/null 2>&1 || true
}
trap restore EXIT

echo "==> Failover test against $BASE (${nodes} nodes, target ${node})"

echo "==> Kill ${node}, ${REQUESTS} requests right after (${KILLS} times)"
for i in $(seq "$KILLS"); do
    docker kill "$node" >/dev/null
    burst "kill #$i"
    if [ "$non200" -eq 0 ]; then
        ok "kill #$i: all ${REQUESTS} requests answered 200 (${retries} saved by the retry)"
    else
        bad "kill #$i: ${non200} of ${REQUESTS} requests did not answer 200"
    fi
    docker start "$node" >/dev/null
    if wait_back; then ok "${node} is back in rotation"; else bad "${node} did not come back"; fi
done

echo "==> Drain ${node}"
$COMPOSE exec -T --index "$NODE" app touch /tmp/drain
burst "drained"
if [ "$non200" -eq 0 ]; then
    ok "all ${REQUESTS} requests answered 200"
else
    bad "${non200} of ${REQUESTS} requests did not answer 200"
fi
if [ "$hits_on_node" -eq 0 ]; then
    ok "none served by the drained node"
else
    bad "${hits_on_node} requests served by the drained node"
fi

echo "==> Undrain ${node}"
$COMPOSE exec -T --index "$NODE" app rm -f /tmp/drain
if wait_back; then ok "${node} serves traffic again"; else bad "${node} did not come back"; fi

if [ "$fail" -ne 0 ]; then
    echo "==> Failover test FAILED"
    exit 1
fi
echo "==> All failover checks passed"
