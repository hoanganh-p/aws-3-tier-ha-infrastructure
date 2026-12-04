#!/bin/bash
# fetch-logs.sh - Fetch logs from CloudWatch and ASG instances via SSM
# Usage: ./fetch-logs.sh [environment] [--service SERVICE] [--hours N] [--follow]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"

ENVIRONMENT="${1:-production}"
SERVICE="all"  # all, backend, user-data, docker-compose, rds
HOURS=1
FOLLOW=false

shift || true
for arg in "$@"; do
    case $arg in
        --service)
            SERVICE="${2:-all}"
            shift
            ;;
        --hours)
            HOURS="${2:-1}"
            shift
            ;;
        --follow|-f) FOLLOW=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [options]

Arguments:
  environment    Environment (production, development) [default: production]

Options:
  --service SVC  Service to fetch logs for (all, backend, user-data, docker-compose, rds) [default: all]
  --hours N      Hours of logs to fetch [default: 1]
  --follow, -f   Follow log stream (CloudWatch Logs only)
  --help, -h     Show this help

Environment Variables:
  AWS_REGION     AWS region [default: us-east-1]
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { log_debug "$@"; }

main() {
    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"

    local asg_name="${TF_ASG_NAME:-}"
    local log_group_prefix="/aws/ec2/TodoAppEc2Stack"

    case $SERVICE in
        backend|all)
            log "Fetching backend logs from ASG instances via SSM..."
            if [[ -n "$asg_name" && "$asg_name" != "None" ]]; then
                local instance_ids
                instance_ids=$(aws autoscaling describe-auto-scaling-groups \
                    --auto-scaling-group-names "$asg_name" \
                    --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId" \
                    --output json \
                    --region "$AWS_REGION")
                local ids=($(echo "$instance_ids" | jq -r '.[]'))

                for id in "${ids[@]}"; do
                    log "--- Instance: $id ---"
                    local cmd="tail -n 100 /opt/todo-app/docker-compose.log 2>/dev/null || echo 'No docker-compose.log'"
                    local output=$(aws_retry ssm send-command \
                        --instance-ids "$id" \
                        --document-name "AWS-RunShellScript" \
                        --parameters "commands=[\"$cmd\"]" \
                        --timeout-seconds 60 \
                        --region "$AWS_REGION" \
                        --output json)
                    local cmd_id=$(echo "$output" | jq -r '.Command.CommandId')
                    wait_for_ssm_command "$cmd_id" 60
                    local result=$(aws_retry ssm list-command-invocations \
                        --command-id "$cmd_id" \
                        --instance-id "$id" \
                        --details \
                        --query "CommandInvocations[0].CommandPlugins[0].Output" \
                        --output text \
                        --region "$AWS_REGION")
                    echo "$result"
                done
            fi
            ;;&
        user-data|all)
            log "Fetching user-data logs from CloudWatch..."
            aws logs filter-log-events \
                --log-group-name "${log_group_prefix}/user-data" \
                --start-time "$(date -d "-${HOURS} hours" +%s)000" \
                --region "$AWS_REGION" \
                --output text \
                --query 'events[*].[eventTimestamp,message]' | \
                while IFS=$'\t' read -r timestamp message; do
                    local dt=$(date -d "@$((timestamp/1000))" '+%H:%M:%S')
                    echo "[$dt] $message"
                done
            ;;&
        docker-compose|all)
            log "Fetching docker-compose logs from CloudWatch..."
            aws logs filter-log-events \
                --log-group-name "${log_group_prefix}/docker-compose" \
                --start-time "$(date -d "-${HOURS} hours" +%s)000" \
                --region "$AWS_REGION" \
                --output text \
                --query 'events[*].[eventTimestamp,message]' | \
                while IFS=$'\t' read -r timestamp message; do
                    local dt=$(date -d "@$((timestamp/1000))" '+%H:%M:%S')
                    echo "[$dt] $message"
                done
            ;;
        rds)
            log "RDS logs - use AWS Console or RDS API for PostgreSQL logs"
            ;;
    esac
}

main "$@"