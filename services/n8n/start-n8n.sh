#!/bin/sh
set -eu

node /opt/dabi/seed-workflows.mjs
exec /docker-entrypoint.sh "$@"
