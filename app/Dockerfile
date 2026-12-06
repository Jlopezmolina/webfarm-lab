# Backend node: Apache httpd + mod_php serving a small diagnostic app.
FROM php:8.3-apache

# Don't advertise versions in headers or error pages.
RUN { \
      echo 'ServerTokens Prod'; \
      echo 'ServerSignature Off'; \
    } > /etc/apache2/conf-available/hardening.conf \
 && a2enconf hardening \
 && echo 'expose_php = Off' > /usr/local/etc/php/conf.d/hardening.ini

COPY --chown=www-data:www-data public/ /var/www/html/

HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=5 \
  CMD curl -fsS -o /dev/null http://127.0.0.1/health.php || exit 1
