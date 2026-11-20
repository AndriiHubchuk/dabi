#!/bin/sh
set -eu
busybox crond -L /dev/stdout
exec /entrypoint.sh "$@"
