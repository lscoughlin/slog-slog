#!/bin/sh
# Run the configured consumer tests with Blaise and a complete logging configuration.
set -eu
if [ "$#" -ne 2 ]; then
  echo "usage: $0 BLAISE CANONICAL_TOML" >&2
  exit 2
fi
exec python3 "$(dirname "$0")/test-configured-slog.py" "$1" "$2"
