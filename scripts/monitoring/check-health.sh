#!/bin/bash
# check-health.sh - Quick health check (alias for deploy/health-check.sh)
# Usage: ./check-health.sh [environment] [--json]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Delegate to the main health check script
exec "$SCRIPT_DIR/../deploy/health-check.sh" "$@"