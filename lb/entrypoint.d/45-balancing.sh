#!/bin/sh
# Translate LB_ALGORITHM into the snippets included by lab.conf:
#   balancing.conf   - balancing directive inside the `farm` upstream
#   farm-cookie.conf - directives inside `location /farm/` (the sticky cookie, if any)
set -eu

dir=/etc/nginx/snippets
algorithm="${LB_ALGORITHM:-round_robin}"
cookie="# no sticky cookie"

case "$algorithm" in
    round_robin|round-robin|rr) directive="# round-robin (nginx default)" ;;
    least_conn|least-conn)      directive="least_conn;" ;;
    ip_hash|ip-hash)            directive="ip_hash;" ;;
    cookie|sticky)
        # Plain `hash`, not `hash ... consistent`: with `server ... resolve` (nginx 1.28 OSS)
        # the consistent ring stays empty and nginx silently falls back to round-robin.
        directive="hash \$farm_sticky_key;"
        cookie="add_header Set-Cookie \$farm_set_cookie;"
        ;;
    *)
        echo "$0: unknown LB_ALGORITHM '$algorithm' (use round_robin, least_conn, ip_hash or cookie)" >&2
        exit 1
        ;;
esac

mkdir -p "$dir"
printf '%s\n' "$directive" > "$dir/balancing.conf"
printf '%s\n' "$cookie" > "$dir/farm-cookie.conf"
echo "$0: load-balancing algorithm: $algorithm"
