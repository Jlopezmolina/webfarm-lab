# Edge load balancer: nginx terminating TLS in front of the backend farm and WordPress.
FROM nginx:1.28-alpine

# openssl generates the self-signed certificate on first start.
RUN apk add --no-cache openssl \
 && rm -f /etc/nginx/conf.d/default.conf \
 && mkdir -p /etc/nginx/certs /etc/nginx/snippets

COPY nginx.conf /etc/nginx/nginx.conf
COPY templates/ /etc/nginx/templates/
COPY snippets/ /etc/nginx/snippets/
COPY --chmod=755 entrypoint.d/ /docker-entrypoint.d/

# Only SITE_URL is substituted into the templates; nginx's own $variables are left untouched.
ENV NGINX_ENVSUBST_FILTER=^SITE_URL$ \
    SITE_URL=https://localhost \
    LB_ALGORITHM=round_robin \
    TLS_CN=localhost

EXPOSE 80 443

HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=5 \
  CMD wget -q -O /dev/null http://127.0.0.1/healthz || exit 1
