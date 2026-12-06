#!/bin/sh
# Generate a self-signed certificate on first start (or when it is about to expire).
# The certs directory is a named volume, so the certificate survives restarts.
set -eu

dir=/etc/nginx/certs
crt="$dir/tls.crt"
key="$dir/tls.key"
cn="${TLS_CN:-localhost}"
san="DNS:localhost,DNS:lb,IP:127.0.0.1"
[ "$cn" = localhost ] || san="DNS:$cn,$san"

if [ -s "$crt" ] && [ -s "$key" ] && openssl x509 -in "$crt" -noout -checkend 86400 >/dev/null 2>&1; then
    echo "$0: using existing certificate $crt"
    exit 0
fi

echo "$0: generating self-signed certificate for CN=$cn"
mkdir -p "$dir"
openssl req -x509 -nodes -days 365 \
    -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$key" -out "$crt" \
    -subj "/O=webfarm-lab/CN=$cn" \
    -addext "subjectAltName=$san" \
    -addext "keyUsage=digitalSignature" \
    -addext "extendedKeyUsage=serverAuth" 2>/dev/null
chmod 600 "$key"
