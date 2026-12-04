#!/bin/bash
# check-health.sh - Quick health check for monitoring/alerting
# Usage: ./check-health.sh [--json] [--verbose]
#
# Exit codes: 0=healthy, 1=unhealthy, 2=error
# Designed for use in cron, CloudWatch Synthetics, or monitoring systems

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

OUTPUT_JSON=false
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --json) OUTPUT_JSON=true ;;
        --verbose|-v) VERBOSE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [options]

Options:
  --json       Output results as JSON
  --verbose, -v Verbose output
  --help, -h   Show this help message

Exit Codes:
  0 - All checks passed
  1 - One or more checks failed
  2 - Error running checks

Environment Variables:
  AWS_REGION          AWS region
  SLACK_WEBHOOK_URL   Webhook for alerting
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

# Health check results
RESULTS=()

add_result() {
    local name="$1"
    local status="$2"  # pass, fail, warn
    local message="$3"
    local timestamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)

    RESULTS+=("{\"name\":\"$name\",\"status\":\"$status\",\"message\":\"$message\",\"timestamp\":\"$timestamp\"}")
}

output_json() {
    local overall="pass"
    for r in "${RESULTS[@]}"; do
        local status=$(echo "$r" | jq -r '.status')
        if [[ "$status" == "fail" ]]; then
            overall="fail"
            break
        elif [[ "$status" == "warn" && "$overall" == "pass" ]]; then
            overall="warn"
        fi
    done

    jq -n \
        --arg overall "$overall" \
        --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --argjson results "$(printf '[%s]' "$(IFS=,; echo "${RESULTS[*]}")")" \
        '{overall: $overall, timestamp: $timestamp, checks: $results}'
}

main() {
    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-us-east-1}"

    # Get instance
    INSTANCE_ID="${TF_INSTANCE_ID:-}"
    INSTANCE_IP="${TF_INSTANCE_PUBLIC_IP:-}"

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        INSTANCE_ID=$(get_instance_id "TodoApp*" "running")
        INSTANCE_IP=$(get_instance_ip "$INSTANCE_ID")
    fi

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        add_result "instance" "fail" "No running instance found"
        [[ "$OUTPUT_JSON" == "true" ]] && output_json
        exit 2
    fi

    # 1. Instance state
    local state=$(aws_retry ec2 describe-instances \
        --instance-ids "$INSTANCE_ID" \
        --query "Reservations[0].Instances[0].State.Name" \
        --output text)

    if [[ "$state" == "running" ]]; then
        add_result "instance_state" "pass" "Instance is running"
    else
        add_result "instance_state" "fail" "Instance state: $state"
    fi

    # 2. SSM agent
    local ping_status=$(aws_retry ssm describe-instance-information \
        --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
        --query "InstanceInformationList[0].PingStatus" \
        --output text 2>/dev/null || echo "NotFound")

    if [[ "$ping_status" == "Online" ]]; then
        add_result "ssm_agent" "pass" "SSM agent online"
    else
        add_result "ssm_agent" "fail" "SSM agent: $ping_status"
    fi

    # 3. HTTP endpoints (with timeout)
    local fe_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://$INSTANCE_IP/" 2>/dev/null || echo "000")
    if [[ "$fe_code" == "200" ]]; then
        add_result "frontend_http" "pass" "Frontend HTTP 200"
    else
        add_result "frontend_http" "fail" "Frontend HTTP $fe_code"
    fi

    local be_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://$INSTANCE_IP/api/tasks" 2>/dev/null || echo "000")
    if [[ "$be_code" == "200" ]]; then
        add_result "backend_http" "pass" "Backend API HTTP 200"
    else
        add_result "backend_http" "fail" "Backend API HTTP $be_code"
    fi

    # 4. Quick container check
    local check_script="cd /opt/todo-app && docker compose -f docker-compose.prod.yml ps --format json 2>/dev/null | head -20"
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$check_script\"]" \
        --timeout-seconds 30 \
        --output json 2>/dev/null || echo '{}')

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId // ""')

    if [[ -n "$cmd_id" && "$cmd_id" != "null" ]]; then
        wait_for_ssm_command "$cmd_id" 30 >/dev/null 2>&1 || true

        local containers_json=$(aws_retry ssm list-command-invocations \
            --command-id "$cmd_id" \
            --details \
            --query "CommandInvocations[0].CommandPlugins[0].Output" \
            --output text 2>/dev/null || echo "")

        if [[ -n "$containers_json" ]]; then
            local running=$(echo "$containers_json" | jq -r 'select(.State=="running") | .Names' 2>/dev/null | wc -l)
            local total=$(echo "$containers_json" | jq -r '.Names' 2>/dev/null | wc -l)

            if [[ $total -gt 0 && $running -eq $total ]]; then
                add_result "containers" "pass" "All $total containers running"
            elif [[ $total -gt 0 ]]; then
                add_result "containers" "fail" "$running/$total containers running"
            else
                add_result "containers" "warn" "Could not determine container status"
            fi
        else
            add_result "containers" "warn" "Container check timeout"
        fi
    else
        add_result "containers" "warn" "SSM command failed"
    fi

    # Output
    if [[ "$OUTPUT_JSON" == "true" ]]; then
        output_json
    else
        # Human readable
        for r in "${RESULTS[@]}"; do
            local name=$(echo "$r" | jq -r '.name')
            local status=$(echo "$r" | jq -r '.status')
            local msg=$(echo "$r" | jq -r '.message')

            case $status in
                pass) echo "✅ $name: $msg" ;;
                fail) echo "❌ $name: $msg" ;;
                warn) echo "⚠️  $name: $msg" ;;
            esac
        done
    fi

    # Exit code
    local has_fail=false
    for r in "${RESULTS[@]}"; do
        if [[ $(echo "$r" | jq -r '.status') == "fail" ]]; then
            has_fail=true
            break
        fi
    done

    if [[ "$has_fail" == "true" ]]; then
        exit 1
    else
        exit 0
    fi
}

main "$@"