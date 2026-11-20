FROM nextcloud:35.0.3-apache
COPY --chmod=0755 start-cron.sh /usr/local/bin/start-nextcloud
ENTRYPOINT ["/usr/local/bin/start-nextcloud"]
CMD ["apache2-foreground"]
