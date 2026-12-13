# Backend node: Apache httpd + mod_php serving a small diagnostic app.
FROM php:8.3-apache

# Don't advertise versions in headers or error pages.
RUN { \
      echo 'ServerTokens Prod'; \
      echo 'ServerSignature Off'; \
    } > /etc/apache2/conf-available/hardening.conf \
 && a2enconf hardening \
 && echo 'expose_php = Off' > /usr/local/etc/php/conf.d/hardening.ini

# Drain mode check before every script (see drain.php and `make drain`).
COPY drain.php /var/www/drain.php
RUN echo 'auto_prepend_file = /var/www/drain.php' > /usr/local/etc/php/conf.d/drain.ini

COPY --chown=www-data:www-data public/ /var/www/html/

HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=5 \
  CMD curl -fsS -o /dev/null http://127.0.0.1/health.php || exit 1
