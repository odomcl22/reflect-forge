#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  ""|--offline) ;;
  *) echo "Usage: ./test.command [--offline]" >&2; exit 2 ;;
esac
for suite in Tests/*.test.cjs Tests/*.test.js Tests/FlowExampleTests.cjs; do
  echo "$suite"
  node "$suite"
done
