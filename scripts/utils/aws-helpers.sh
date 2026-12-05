#!/bin/bash
# aws-helpers.sh - Shared AWS utility functions
# Source this file: source "$(dirname "$0")/aws-helpers.sh"

set -euo pipefail

# Colors
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m' # No Color

# AWS retry wrapper with exponential backoff
aws_retry() {
    local max_attempts=5
    local attempt=1
    local delay=2

    while true; do
        if "$@" 2>/dev/null; then
            return 0
        fi

        if [[ $attempt -ge $max_attempts ]]; then
            return 1
        fi

        debug "AWS command failed (attempt $attempt/$max_attempts), retrying in ${delay}s..."
        sleep $delay
        delay=$((delay * 2))
        ((attempt++))
    done
}

# Logging functions
log_info() {
    echo -e "${GREEN}[$(date '+%H:%M:%S')]${NC} $*"
}

log_warn() {
    echo -e "${YELLOW}[$(date '+%H:%M:%S')] WARNING:${NC} $*" >&2
}

log_error() {
    echo -e "${RED}[$(date '+%H:%M:%S')] ERROR:${NC} $*" >&2
}

log_debug() {
    [[ "${DEBUG:-false}" == "true" ]] && echo -e "${BLUE}[$(date '+%H:%M:%S')] DEBUG:${NC} $*" >&2
}

# Get SSM parameter
get_ssm_param() {
    local name="$1"
    local decrypt="${2:-false}"
    local region="${AWS_REGION:-us-east-1}"

    aws_retry aws ssm get-parameter \
        --name "$name" \
        --with-decryption "$decrypt" \
        --region "$region" \
        --query "Parameter.Value" \
        --output text 2>/dev/null || echo ""
}

# Put SSM parameter
put_ssm_param() {
    local name="$1"
    local value="$2"
    local type="${3:-String}"
    local description="${4:-}"
    local region="${AWS_REGION:-us-east-1}"
    local key_id="${5:-}"

    local args=(
        --name "$name"
        --value "$value"
        --type "$type"
        --overwrite
        --region "$region"
    )

    [[ -n "$description" ]] && args+=(--description "$description")
    [[ -n "$key_id" ]] && args+=(--key-id "$key_id")

    aws_retry aws ssm put-parameter "${args[@]}" >/dev/null
}

# Check if ECR image exists
ecr_image_exists() {
    local repo="$1"
    local tag="$2"
    local registry_id="${ECR_PUBLIC_REGISTRY_ID:?ECR_PUBLIC_REGISTRY_ID is required}"

    aws_retry aws ecr-public describe-images \
        --repository-name "$repo" \
        --registry-id "$registry_id" \
        --image-ids imageTag="$tag" \
        --region us-east-1 \
        --query 'imageDetails[0].imageDigest' \
        --output text 2>/dev/null | grep -q '^sha256:'
}

# Get EC2 instance ID by tag
get_instance_id() {
    local name_tag="$1"
    local state="${2:-running}"
    local region="${AWS_REGION:-us-east-1}"

    aws_retry aws ec2 describe-instances \
        --filters "Name=tag:Name,Values=$name_tag" "Name=instance-state-name,Values=$state" \
        --query "Reservations[0].Instances[0].InstanceId" \
        --output text \
        --region "$region" 2>/dev/null || echo "None"
}

# Get EC2 instance public IP
get_instance_ip() {
    local instance_id="$1"
    local region="${AWS_REGION:-us-east-1}"

    aws_retry aws ec2 describe-instances \
        --instance-ids "$instance_id" \
        --query "Reservations[0].Instances[0].PublicIpAddress" \
        --output text \
        --region "$region" 2>/dev/null || echo "None"
}

# Wait for HTTP endpoint
wait_for_http() {
    local url="$1"
    local timeout="${2:-60}"
    local interval="${3:-5}"
    local expected_code="${4:-200}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    while [[ $(date +%s) -lt $end_time ]]; do
        local http_code
        http_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$url" 2>/dev/null || echo "000")

        if [[ "$http_code" == "$expected_code" ]]; then
            return 0
        fi

        sleep "$interval"
    done

    return 1
}

# Wait for SSM command completion
wait_for_ssm_command() {
    local command_id="$1"
    local timeout="${2:-300}"
    local region="${AWS_REGION:-us-east-1}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    while [[ $(date +%s) -lt $end_time ]]; do
        local status
        status=$(aws_retry aws ssm list-commands \
            --command-id "$command_id" \
            --region "$region" \
            --query "Commands[0].Status" \
            --output text 2>/dev/null || echo "Unknown")

        case "$status" in
            "Success")
                return 0
                ;;
            "Failed"|"Cancelled"|"TimedOut"|"Cancelling")
                return 1
                ;;
            *)
                sleep 5
                ;;
        esac
    done

    return 1
}

# Send notification (Slack webhook)
send_notification() {
    local message="$1"
    local color="${2:-#36a64f}"
    local webhook_url="${SLACK_WEBHOOK_URL:-}"

    if [[ -z "$webhook_url" ]]; then
        debug "No SLACK_WEBHOOK_URL configured, skipping notification"
        return 0
    fi

    local payload=$(jq -n \
        --arg text "$message" \
        --arg color "$color" \
        '{attachments: [{color: $color, text: $text}]}')

    curl -s -X POST "$webhook_url" \
        -H 'Content-Type: application/json' \
        -d "$payload" >/dev/null || log_warn "Failed to send notification"
}

# Export functions for use in sourced scripts
export -f aws_retry log_info log_warn log_error log_debug
export -f get_ssm_param put_ssm_param ecr_image_exists
export -f get_instance_id get_instance_ip wait_for_http wait_for_ssm_command send_notification