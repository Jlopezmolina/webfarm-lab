#!/usr/bin/env bash
# Load test the farm through the balancer with ApacheBench, then report how the
# requests were spread across backend nodes (from nginx's upstream log).
#
#   REQUESTS=2000 CONCURRENCY=20 URL_PATH=/farm/whoami.php ./scripts/bench.sh
#
# ab does not keep cookies: every request looks like a new visitor. COOKIE='name=value'
# sends that cookie with every request, i.e. one visitor (see LB_ALGORITHM=cookie).
set -euo pipefail

REQUESTS="${REQUESTS:-2000}"
CONCURRENCY="${CONCURRENCY:-20}"
URL_PATH="${URL_PATH:-/farm/whoami.php}"
NETWORK="${NETWORK:-webfarm-lab-edge}"
AB_IMAGE="${AB_IMAGE:-httpd:2.4-alpine}"
COMPOSE="${COMPOSE:-docker compose}"
COOKIE="${COOKIE:-}"

cd "$(dirname "$0")/.."

if ! $COMPOSE ps --status running -q lb | grep -q .; then
    echo "bench: the stack is not running (try: make up)" >&2
    exit 1
fi

algorithm="$($COMPOSE exec -T lb printenv LB_ALGORITHM)"
nodes="$($COMPOSE ps -q app | wc -l)"

echo "==> ${REQUESTS} requests, concurrency ${CONCURRENCY}, ${URL_PATH}"
echo "    algorithm: ${algorithm}, backend nodes: ${nodes}"
ab_args=()
if [ -n "$COOKIE" ]; then
    echo "    cookie: ${COOKIE}"
    ab_args+=(-C "$COOKIE")
fi
echo

# Start from an empty upstream log so the report covers this run only.
$COMPOSE exec -T lb sh -c ': > /var/log/nginx/farm.log'

# ab runs in a container on the same network, so results don't depend on host tools.
docker run --rm --quiet --network "$NETWORK" "$AB_IMAGE" \
    ab -q -k -n "$REQUESTS" -c "$CONCURRENCY" "${ab_args[@]}" "https://lb${URL_PATH}" \
    | sed -n '/^Complete requests/,/^Transfer rate/p;/Percentage of the requests/,$p'

# Map backend IP -> container name.
declare -A names=()
while read -r ip name; do
    names["$ip"]="${name#/}"
done < <($COMPOSE ps -q app | xargs -r docker inspect \
    -f "{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}} {{.Name}}")

echo
echo "==> Distribution across nodes"
$COMPOSE exec -T lb cat /var/log/nginx/farm.log \
    | awk '{ split($2, a, ", "); for (i in a) { sub(/:[0-9]+$/, "", a[i]); print a[i] } }' \
    | sort | uniq -c | sort -rn \
    | while read -r count ip; do
        name="${names[$ip]:-$ip}"
        pct=$(( count * 100 / REQUESTS ))
        bar=$(printf '%*s' $(( pct / 2 )) '' | tr ' ' '#')
        printf '    %-22s %6d  %3d%%  %s\n' "$name" "$count" "$pct" "$bar"
      done
