#!/bin/bash
# health-check.sh - Comprehensive health checks for deployment validation
# Usage: ./health-check.sh [environment] [pre|post] [--verbose]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

ENVIRONMENT="${1:-production}"
CHECK_TYPE="${2:-post}"  # pre or post
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --verbose|-v) VERBOSE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [pre|post] [options]

Arguments:
  environment    Deployment environment (production, staging) [default: production]
  check_type     Type of check: pre (before deploy) or post (after deploy) [default: post]

Options:
  --verbose, -v  Verbose output
  --help, -h     Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
  SLACK_WEBHOOK_URL   Webhook for notifications
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/wait-for.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

# Use log_info, log_warn, log_error, log_debug from aws-helpers.sh
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { [[ "$VERBOSE" == "true" ]] && log_debug "$@"; }

# Health check results
CHECKS_PASSED=0
CHECKS_FAILED=0
CHECKS_WARNED=0

record_pass() { ((CHECKS_PASSED++)); log "✅ PASS: $*"; }
record_fail() { ((CHECKS_FAILED++)); error "❌ FAIL: $*"; }
record_warn() { ((CHECKS_WARNED++)); warn "⚠️  WARN: $*"; }

# Load configuration
load_config() {
    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-us-east-1}"

    INSTANCE_ID="${TF_INSTANCE_ID:-}"
    INSTANCE_IP="${TF_INSTANCE_PUBLIC_IP:-}"

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        INSTANCE_ID=$(get_instance_id "TodoApp*" "running")
        INSTANCE_IP=$(get_instance_ip "$INSTANCE_ID")
    fi

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        error "Could not find running EC2 instance"
        exit 1
    fi

    debug "Instance: $INSTANCE_ID ($INSTANCE_IP)"
}

# Check 1: EC2 Instance State
check_instance_state() {
    debug "Checking EC2 instance state..."
    local state=$(aws_retry ec2 describe-instances \
        --instance-ids "$INSTANCE_ID" \
        --query "Reservations[0].Instances[0].State.Name" \
        --output text)

    if [[ "$state" == "running" ]]; then
        record_pass "EC2 instance is running"
    else
        record_fail "EC2 instance state: $state (expected: running)"
    fi
}

# Check 2: SSM Agent Status
check_ssm_agent() {
    debug "Checking SSM agent status..."
    local ping_status=$(aws_retry ssm describe-instance-information \
        --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
        --query "InstanceInformationList[0].PingStatus" \
        --output text 2>/dev/null || echo "NotFound")

    if [[ "$ping_status" == "Online" ]]; then
        record_pass "SSM agent is online"
    else
        record_fail "SSM agent status: $ping_status (expected: Online)"
    fi
}

# Check 3: HTTP Endpoints
check_http_endpoints() {
    debug "Checking HTTP endpoints..."

    # Frontend
    local fe_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "http://$INSTANCE_IP/" 2>/dev/null || echo "000")
    if [[ "$fe_code" == "200" ]]; then
        record_pass "Frontend HTTP 200"
    else
        record_fail "Frontend HTTP $fe_code (expected: 200)"
    fi

    # Backend API
    local be_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "http://$INSTANCE_IP/api/tasks" 2>/dev/null || echo "000")
    if [[ "$be_code" == "200" ]]; then
        record_pass "Backend API HTTP 200"
    else
        record_fail "Backend API HTTP $be_code (expected: 200)"
    fi

    # API response validation (post-deploy only)
    if [[ "$CHECK_TYPE" == "post" ]]; then
        local api_response=$(curl -s --max-time 10 "http://$INSTANCE_IP/api/tasks" 2>/dev/null || echo "")
        if echo "$api_response" | jq -e '.[]' >/dev/null 2>&1; then
            record_pass "Backend API returns valid JSON array"
        else
            record_warn "Backend API response may not be valid JSON array"
        fi
    fi
}

# Check 4: Docker Containers
check_docker_containers() {
    debug "Checking Docker containers..."

    local check_script="cd /opt/todo-app && docker compose -f docker-compose.prod.yml ps --format json"
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$check_script\"]" \
        --timeout-seconds 60 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 60

    local containers_json=$(aws_retry ssm list-command-invocations \
        --command-id "$cmd_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    debug "Container status:\n$containers_json"

    if [[ -z "$containers_json" || "$containers_json" == "None" ]]; then
        record_fail "No container status returned"
        return
    fi

    # Count running containers
    local running_count=$(echo "$containers_json" | jq -r 'select(.State=="running") | .Names' 2>/dev/null | wc -l)
    local total_count=$(echo "$containers_json" | jq -r '.Names' 2>/dev/null | wc -l)

    if [[ $total_count -eq 0 ]]; then
        record_fail "No containers found"
        return
    fi

    if [[ $running_count -eq $total_count ]]; then
        record_pass "All $total_count containers running"
    else
        record_fail "Only $running_count/$total_count containers running"
    fi

    # Check specific containers
    local expected_containers=("todo-app-frontend" "todo-app-backend" "todo-app-db")
    for container in "${expected_containers[@]}"; do
        local state=$(echo "$containers_json" | jq -r "select(.Names==\"$container\") | .State" 2>/dev/null || echo "missing")
        if [[ "$state" == "running" ]]; then
            record_pass "Container $container is running"
        elif [[ "$state" == "missing" ]]; then
            record_warn "Container $container not found"
        else
            record_fail "Container $container state: $state"
        fi
    done
}

# Check 5: Database Connectivity
check_database() {
    debug "Checking database connectivity..."

    local db_script="cd /opt/todo-app && source /tmp/db_password.txt && docker compose -f docker-compose.prod.yml exec -T db pg_isready -U todo_user -d todo_app_aws_ec2_db"
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$db_script\"]" \
        --timeout-seconds 60 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 60

    local db_output=$(aws_retry ssm list-command-invocations \
        --command-id "$cmd_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    if echo "$db_output" | grep -q "accepting connections"; then
        record_pass "Database accepting connections"
    else
        record_fail "Database not accepting connections"
        debug "DB output: $db_output"
    fi
}

# Check 6: Disk Space
check_disk_space() {
    debug "Checking disk space..."

    local disk_script="df -h / | tail -1"
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$disk_script\"]" \
        --timeout-seconds 30 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 30

    local disk_output=$(aws_retry ssm list-command-invocations \
        --command-id "$cmd_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    debug "Disk output: $disk_output"

    local usage=$(echo "$disk_output" | awk 'NR==2 {print $5}' | sed 's/%//')
    if [[ -n "$usage" && "$usage" -lt 80 ]]; then
        record_pass "Disk usage: ${usage}%"
    elif [[ -n "$usage" && "$usage" -lt 90 ]]; then
        record_warn "Disk usage: ${usage}% (approaching limit)"
    else
        record_fail "Disk usage: ${usage}% (critical)"
    fi
}

# Check 7: Memory Usage
check_memory() {
    debug "Checking memory usage..."

    local mem_script="free | grep Mem | awk '{printf \"%.0f\", \$3/\$2 * 100}'"
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$mem_script\"]" \
        --timeout-seconds 30 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 30

    local mem_output=$(aws_retry ssm list-command-invocations \
        --command-id "$cmd_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    local usage=$(echo "$mem_output" | tr -d '\r\n')
    if [[ -n "$usage" && "$usage" -lt 80 ]]; then
        record_pass "Memory usage: ${usage}%"
    elif [[ -n "$usage" && "$usage" -lt 90 ]]; then
        record_warn "Memory usage: ${usage}% (high)"
    else
        record_fail "Memory usage: ${usage}% (critical)"
    fi
}

# Check 8: CloudWatch Agent
check_cloudwatch_agent() {
    debug "Checking CloudWatch agent..."

    local cw_script="systemctl is-active amazon-cloudwatch-agent"
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$cw_script\"]" \
        --timeout-seconds 30 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 30

    local cw_output=$(aws_retry ssm list-command-invocations \
        --command-id "$cmd_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    if echo "$cw_output" | grep -q "active"; then
        record_pass "CloudWatch agent is active"
    else
        record_warn "CloudWatch agent not active: $cw_output"
    fi
}

# Check 9: SSL Certificate (if domain configured)
check_ssl_certificate() {
    debug "Checking SSL certificate..."

    # Only check if domain is configured
    local domain=$(get_ssm_param "/todo-app/${ENVIRONMENT}/domain" false 2>/dev/null || echo "")

    if [[ -z "$domain" || "$domain" == "None" ]]; then
        debug "No domain configured, skipping SSL check"
        return
    fi

    local cert_info=$(echo | openssl s_client -connect "$domain:443" -servername "$domain" 2>/dev/null | openssl x509 -noout -dates 2>/dev/null)

    if [[ -n "$cert_info" ]]; then
        local not_after=$(echo "$cert_info" | grep "notAfter" | cut -d= -f2)
        local expiry_epoch=$(date -d "$not_after" +%s 2>/dev/null || date -j -f "%b %d %H:%M:%S %Y %Z" "$not_after" +%s 2>/dev/null)
        local now_epoch=$(date +%s)
        local days_left=$(( (expiry_epoch - now_epoch) / 86400 ))

        if [[ $days_left -gt 30 ]]; then
            record_pass "SSL certificate valid for $days_left days"
        elif [[ $days_left -gt 7 ]]; then
            record_warn "SSL certificate expires in $days_left days"
        else
            record_fail "SSL certificate expires in $days_left days (critical)"
        fi
    else
        record_fail "Could not retrieve SSL certificate"
    fi
}

# Check 10: Deployment Version
check_deployment_version() {
    debug "Checking deployment version..."

    local current_tag=$(get_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" false 2>/dev/null || echo "unknown")
    log "Current deployed version: $current_tag"

    if [[ "$current_tag" != "unknown" && "$current_tag" != "None" ]]; then
        record_pass "Deployment version tracked: $current_tag"
    else
        record_warn "No deployment version recorded in SSM"
    fi
}

# Print summary
print_summary() {
    echo
    log "=========================================="
    log "Health Check Summary ($CHECK_TYPE-deploy)"
    log "Environment: $ENVIRONMENT"
    log "Instance: $INSTANCE_ID ($INSTANCE_IP)"
    log "=========================================="
    log "Passed:  $CHECKS_PASSED"
    log "Warnings: $CHECKS_WARNED"
    log "Failed:  $CHECKS_FAILED"
    log "=========================================="

    if [[ $CHECKS_FAILED -gt 0 ]]; then
        error "Health checks FAILED"
        return 1
    elif [[ $CHECKS_WARNED -gt 0 ]]; then
        warn "Health checks PASSED with warnings"
        return 0
    else
        log "All health checks PASSED"
        return 0
    fi
}

# Main
main() {
    log "=========================================="
    log "Starting $CHECK_TYPE-deployment health checks"
    log "Environment: $ENVIRONMENT"
    log "=========================================="

    load_config

    # Run checks
    check_instance_state
    check_ssm_agent
    check_http_endpoints
    check_docker_containers
    check_database
    check_disk_space
    check_memory
    check_cloudwatch_agent
    check_ssl_certificate
    check_deployment_version

    print_summary
}

main "$@"