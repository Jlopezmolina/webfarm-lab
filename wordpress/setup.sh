#!/bin/sh
# Install WordPress non-interactively. Idempotent: does nothing if it is already installed.
set -eu

cd /var/www/html

# wp-config.php is written by the wordpress container's entrypoint on first start.
i=0
until [ -f wp-config.php ]; do
    i=$((i + 1))
    [ "$i" -ge 60 ] && { echo "wp-setup: wp-config.php not found after 60s" >&2; exit 1; }
    sleep 1
done

if wp core is-installed 2>/dev/null; then
    echo "wp-setup: WordPress already installed at $SITE_URL"
    exit 0
fi

wp core install \
    --url="$SITE_URL" \
    --title="$WP_TITLE" \
    --admin_user="$WP_ADMIN_USER" \
    --admin_password="$WP_ADMIN_PASSWORD" \
    --admin_email="$WP_ADMIN_EMAIL" \
    --skip-email

wp rewrite structure '/%postname%/' --hard >/dev/null 2>&1 || true
echo "wp-setup: WordPress installed at $SITE_URL (user: $WP_ADMIN_USER)"
