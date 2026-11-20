#!/bin/sh
set -eu

node /opt/source-bridge/seed-workflows.mjs
exec /docker-entrypoint.sh "$@"
