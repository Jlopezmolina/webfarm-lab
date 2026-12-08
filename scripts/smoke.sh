#!/usr/bin/env bash
# End-to-end smoke test against a running stack:
#   - HTTP redirects to HTTPS
#   - WordPress answers 200 over HTTPS
#   - the farm diagnostic page answers 200
#   - requests are spread over more than one backend node
#   - with LB_ALGORITHM=cookie: the sticky cookie pins a client and its PHP session to one node
set -euo pipefail

cd "$(dirname "$0")/.."
if [ -f .env ]; then
    set -a
    # shellcheck source=/dev/null
    . ./.env
    set +a
fi

BASE="${SITE_URL:-https://localhost}"
HTTP_BASE="http://localhost:${HTTP_PORT:-80}"
SAMPLES="${SAMPLES:-30}"
MIN_BACKENDS="${MIN_BACKENDS:-2}"

fail=0
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        printf '  ok    %s (%s)\n' "$1" "$3"
    else
        printf '  FAIL  %s: expected %s, got %s\n' "$1" "$2" "$3"
        fail=1
    fi
}
code() { curl -ksS -o /dev/null -w '%{http_code}' --max-time 10 "$@" || echo 000; }

echo "==> Smoke test against $BASE"
check "HTTP redirects to HTTPS"   301 "$(code "$HTTP_BASE/")"
check "WordPress over HTTPS"      200 "$(code "$BASE/")"
check "WordPress login page"      200 "$(code "$BASE/wp-login.php")"
check "farm diagnostic page"      200 "$(code "$BASE/farm/")"
check "farm JSON endpoint"        200 "$(code "$BASE/farm/whoami.php")"
check "TLS certificate subject"   "localhost" \
    "$(echo | openssl s_client -connect "localhost:${HTTPS_PORT:-443}" -servername localhost 2>/dev/null \
        | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
        | awk -F'= ' '/commonName/ {print $2}')"

echo "==> Distribution over $SAMPLES requests"
backends="$(
    for _ in $(seq "$SAMPLES"); do
        curl -ksS -D - -o /dev/null --max-time 10 "$BASE/farm/whoami.php" \
            | awk 'tolower($1) == "x-backend:" { print $2 }' | tr -d '\r'
    done | sort | uniq -c
)"
while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$backends"
distinct="$(echo "$backends" | grep -c . || true)"
if [ "$distinct" -ge "$MIN_BACKENDS" ]; then
    printf '  ok    served by %s backends (min %s)\n' "$distinct" "$MIN_BACKENDS"
else
    printf '  FAIL  served by %s backends, expected at least %s\n' "$distinct" "$MIN_BACKENDS"
    fail=1
fi

# Sticky sessions: only when the balancer runs with LB_ALGORITHM=cookie.
ALGORITHM="${ALGORITHM:-$(docker compose exec -T lb printenv LB_ALGORITHM 2>/dev/null || echo unknown)}"
if [ "$ALGORITHM" = "cookie" ]; then
    echo "==> Sticky sessions (algorithm: cookie)"
    jar="$(mktemp)"
    trap 'rm -f "$jar"' EXIT
    set_cookie="$(curl -ksS -c "$jar" -D - -o /dev/null --max-time 10 "$BASE/farm/whoami.php" \
        | awk 'tolower($1) == "set-cookie:" && $2 ~ /^farm_sid=/' | tr -d '\r')"
    check "balancer sets farm_sid cookie" yes "$([ -n "$set_cookie" ] && echo yes || echo no)"
    check "cookie scoped to /farm/, Secure, HttpOnly" yes \
        "$(grep -q 'Path=/farm/; Secure; HttpOnly' <<< "$set_cookie" && echo yes || echo no)"
    check "WordPress gets no farm_sid cookie" 0 \
        "$(curl -ksS -D - -o /dev/null --max-time 10 "$BASE/" | grep -ci 'set-cookie: farm_sid' || true)"
    sticky="$(
        for _ in $(seq 10); do
            curl -ksS -b "$jar" -D - -o /dev/null --max-time 10 "$BASE/farm/whoami.php" \
                | awk 'tolower($1) == "x-backend:" { print $2 }' | tr -d '\r'
        done | sort -u | grep -c . || true
    )"
    check "10 requests with the cookie hit one node" 1 "$sticky"
    visits=0
    for _ in $(seq 5); do
        visits="$(curl -ksS -b "$jar" -c "$jar" --max-time 10 "$BASE/farm/session.php" \
            | sed -n 's/.*"visits": \([0-9]*\).*/\1/p')"
    done
    check "PHP session survives 5 requests" 5 "${visits:-none}"
else
    echo "==> Sticky sessions: skipped (algorithm: $ALGORITHM)"
fi

if [ "$fail" -ne 0 ]; then
    echo "==> Smoke test FAILED"
    exit 1
fi
echo "==> All checks passed"
