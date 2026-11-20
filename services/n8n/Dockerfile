FROM n8nio/n8n:2.48.6

COPY --chmod=0755 start-n8n.sh /usr/local/bin/start-n8n
COPY seed-workflows.mjs /opt/source-bridge/seed-workflows.mjs
ENTRYPOINT ["tini", "--", "/usr/local/bin/start-n8n"]
