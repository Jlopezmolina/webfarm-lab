#!/bin/sh
# Translate LB_ALGORITHM into the balancing directive included by the `farm` upstream.
set -eu

out=/etc/nginx/snippets/balancing.conf
algorithm="${LB_ALGORITHM:-round_robin}"

case "$algorithm" in
    round_robin|round-robin|rr) directive="# round-robin (nginx default)" ;;
    least_conn|least-conn)      directive="least_conn;" ;;
    ip_hash|ip-hash)            directive="ip_hash;" ;;
    *)
        echo "$0: unknown LB_ALGORITHM '$algorithm' (use round_robin, least_conn or ip_hash)" >&2
        exit 1
        ;;
esac

mkdir -p "$(dirname "$out")"
printf '%s\n' "$directive" > "$out"
echo "$0: load-balancing algorithm: $algorithm"
