#!/bin/sh
set -eu

node /opt/n8n/seed-workflows.mjs
exec /docker-entrypoint.sh "$@"
