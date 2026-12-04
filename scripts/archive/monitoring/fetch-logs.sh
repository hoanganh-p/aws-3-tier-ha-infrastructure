#!/bin/bash
# fetch-logs.sh - Fetch CloudWatch logs for debugging
# Usage: ./fetch-logs.sh [log-group] [--since N] [--follow] [--filter PATTERN]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

LOG_GROUP=""
SINCE="1h"
FOLLOW=false
FILTER_PATTERN=""

for arg in "$@"; do
    case $arg in
        --since) SINCE="${2:-1h}"; shift ;;
        --follow|-f) FOLLOW=true ;;
        --filter) FILTER_PATTERN="${2:-}"; shift ;;
        --help|-h)
            cat <<EOF
Usage: $0 [log-group] [options]

Log Groups:
  user-data       - User data script logs
  docker-compose  - Docker compose logs
  nginx-access    - Nginx access logs
  nginx-error     - Nginx error logs
  all             - All log groups (default)

Options:
  --since DURATION    How far back to fetch (1h, 30m, 1d, etc.) [default: 1h]
  --follow, -f        Follow logs (like tail -f)
  --filter PATTERN    Filter pattern (CloudWatch Logs filter syntax)
  --help, -h          Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
EOF
            exit 0
            ;;
        *)
            if [[ -z "$LOG_GROUP" ]]; then
                LOG_GROUP="$arg"
            fi
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

# Use log_info, log_warn, log_error from aws-helpers.sh
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }

# Default log groups
DEFAULT_GROUPS=(
    "/aws/ec2/todo-app/user-data"
    "/aws/ec2/todo-app/docker-compose"
    "/aws/ec2/todo-app/nginx-access"
    "/aws/ec2/todo-app/nginx-error"
)

# Parse since duration to seconds
parse_since() {
    local since="$1"
    local num=$(echo "$since" | sed 's/[^0-9]//g')
    local unit=$(echo "$since" | sed 's/[0-9]//g')

    case "$unit" in
        s|sec|secs) echo "$num" ;;
        m|min|mins) echo $((num * 60)) ;;
        h|hr|hrs) echo $((num * 3600)) ;;
        d|day|days) echo $((num * 86400)) ;;
        *) echo 3600 ;;
    esac
}

fetch_logs() {
    local group="$1"
    local since_seconds=$(parse_since "$SINCE")
    local start_time=$(($(date +%s) - since_time))
    local start_time_ms=$((start_time * 1000))

    log "Fetching logs from: $group"

    local filter_args=()
    if [[ -n "$FILTER_PATTERN" ]]; then
        filter_args=(--filter-pattern "$FILTER_PATTERN")
    fi

    if [[ "$FOLLOW" == "true" ]]; then
        # Use tail-like approach with polling
        local next_token=""
        while true; do
            local args=(
                logs get-log-events
                --log-group-name "$group"
                --start-time "$start_time_ms"
                --limit 100
                "${filter_args[@]}"
            )
            [[ -n "$next_token" ]] && args+=(--next-token "$next_token")

            local result=$(aws "${args[@]}" --output json 2>/dev/null || echo '{}')
            local events=$(echo "$result" | jq -r '.events[]? | "\(.timestamp) \(.message)"' 2>/dev/null)

            if [[ -n "$events" ]]; then
                echo "$events" | while IFS= read -r line; do
                    local ts=$(echo "$line" | awk '{print $1}')
                    local msg=$(echo "$line" | cut -d' ' -f2-)
                    local human_ts=$(date -d "@$((ts/1000))" '+%H:%M:%S' 2>/dev/null || date -r $((ts/1000)) '+%H:%M:%S' 2>/dev/null)
                    echo -e "${BLUE}[$human_ts]${NC} $msg"
                done
            fi

            next_token=$(echo "$result" | jq -r '.nextForwardToken // ""')
            [[ "$next_token" == "null" || -z "$next_token" ]] && next_token=""

            sleep 2
        done
    else
        # One-time fetch
        local result=$(aws logs get-log-events \
            --log-group-name "$group" \
            --start-time "$start_time_ms" \
            --limit 500 \
            "${filter_args[@]}" \
            --output json 2>/dev/null || echo '{}')

        echo "$result" | jq -r '.events[]? | "\(.timestamp) \(.message)"' 2>/dev/null | while IFS= read -r line; do
            local ts=$(echo "$line" | awk '{print $1}')
            local msg=$(echo "$line" | cut -d' ' -f2-)
            local human_ts=$(date -d "@$((ts/1000))" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date -r $((ts/1000)) '+%Y-%m-%d %H:%M:%S' 2>/dev/null)
            echo -e "${BLUE}[$human_ts]${NC} $msg"
        done
    fi
}

main() {
    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-us-east-1}"

    local groups=()

    if [[ -z "$LOG_GROUP" || "$LOG_GROUP" == "all" ]]; then
        groups=("${DEFAULT_GROUPS[@]}")
    else
        # Check if it's a short name
        case "$LOG_GROUP" in
            user-data) groups=("/aws/ec2/todo-app/user-data") ;;
            docker-compose) groups=("/aws/ec2/todo-app/docker-compose") ;;
            nginx-access) groups=("/aws/ec2/todo-app/nginx-access") ;;
            nginx-error) groups=("/aws/ec2/todo-app/nginx-error") ;;
            *) groups=("$LOG_GROUP") ;;
        esac
    fi

    for group in "${groups[@]}"; do
        # Check if log group exists
        if aws_retry logs describe-log-groups --log-group-name-prefix "$group" --query "logGroups[0].logGroupName" --output text 2>/dev/null | grep -q "^$group$"; then
            fetch_logs "$group"
        else
            warn "Log group not found: $group"
        fi
    done
}

main "$@"