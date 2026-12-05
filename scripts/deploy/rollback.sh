#!/bin/bash
# rollback.sh - Rollback deployment to previous image tag
# Usage: ./rollback.sh [environment] [previous_image_tag] [--force]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"

ENVIRONMENT="${1:-production}"
PREVIOUS_TAG="${2:-}"
FORCE=false

for arg in "$@"; do
    case $arg in
        --force) FORCE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [previous_image_tag] [options]

Arguments:
  environment           Environment to rollback (production, development) [default: production]
  previous_image_tag    Specific tag to rollback to (optional, uses SSM if not provided)

Options:
  --force               Skip confirmation prompt
  --help, -h            Show this help

Environment Variables:
  AWS_REGION            AWS region [default: us-east-1]
  ECR_REPOSITORY        ECR Public registry alias used in image URLs
  ECR_PUBLIC_REGISTRY_ID AWS account ID that owns the ECR Public repository
  SLACK_WEBHOOK_URL     Webhook for notifications
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"
source "$SCRIPT_DIR/../utils/wait-for.sh"

log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { log_debug "$@"; }

ROLLBACK_ID="rollback-$(date +%Y%m%d-%H%M%S)-$$"
ASG_NAME=""
ALB_DNS=""
CLOUDFRONT_URL=""
INSTANCE_IDS=()

confirm() {
    if [[ "$FORCE" == "true" ]]; then
        return 0
    fi
    echo -n "⚠️  Rollback $ENVIRONMENT to ${PREVIOUS_TAG:-<from SSM>}? [y/N] "
    read -r response
    [[ "$response" =~ ^[Yy]$ ]] || { log "Rollback cancelled"; exit 1; }
}

main() {
    log "=========================================="
    log "Starting rollback: $ROLLBACK_ID"
    log "Environment: $ENVIRONMENT"
    log "=========================================="

    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"
    export ECR_REPOSITORY="${ECR_REPOSITORY:-${TF_ECR_REPOSITORY_ID:-}}"
    if [[ -z "$ECR_REPOSITORY" ]]; then
        error "ECR_REPOSITORY is required (set it in the environment or Terraform)"
        exit 1
    fi
    if [[ -z "${ECR_PUBLIC_REGISTRY_ID:-}" ]]; then
        error "ECR_PUBLIC_REGISTRY_ID is required to validate ECR Public images"
        exit 1
    fi
    if [[ ! "$ECR_REPOSITORY" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        error "ECR_REPOSITORY contains unsupported characters"
        exit 1
    fi

    ASG_NAME="${TF_ASG_NAME:-}"
    ALB_DNS="${TF_ALB_DNS_NAME:-}"
    CLOUDFRONT_URL="${TF_CLOUDFRONT_DISTRIBUTION_URL:-}"

    if [[ -z "$ASG_NAME" || "$ASG_NAME" == "None" ]]; then
        error "ASG name not found in Terraform outputs"
        exit 1
    fi
    if [[ -z "$CLOUDFRONT_URL" || "$CLOUDFRONT_URL" == "None" ]]; then
        error "CloudFront URL not found in Terraform outputs"
        exit 1
    fi

    # Get target tag
    if [[ -z "$PREVIOUS_TAG" ]]; then
        PREVIOUS_TAG=$(get_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" false 2>/dev/null || echo "")
    fi

    if [[ -z "$PREVIOUS_TAG" || "$PREVIOUS_TAG" == "None" ]]; then
        error "No previous tag specified and none found in SSM"
        exit 1
    fi
    if [[ ! "$PREVIOUS_TAG" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        error "Image tag contains unsupported characters"
        exit 1
    fi

    log "Rolling back to: $PREVIOUS_TAG"
    confirm

    # Validate ECR image exists
    if ! ecr_image_exists "todo-app-backend" "$PREVIOUS_TAG"; then
        error "Rollback image not found in ECR: ${ECR_REPOSITORY}/todo-app-backend:$PREVIOUS_TAG"
        exit 1
    fi

    # Get ASG instances
    local instance_ids_json
    instance_ids_json=$(aws autoscaling describe-auto-scaling-groups \
        --auto-scaling-group-names "$ASG_NAME" \
        --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId" \
        --output json \
        --region "$AWS_REGION")
    INSTANCE_IDS=($(echo "$instance_ids_json" | jq -r '.[]'))

    if [[ ${#INSTANCE_IDS[@]} -eq 0 ]]; then
        error "No InService instances found in ASG"
        exit 1
    fi

    log "Rolling back ${#INSTANCE_IDS[@]} instance(s): ${INSTANCE_IDS[*]}"

    # Deploy rollback via SSM
    local rollback_script=$(cat <<'SCRIPT_EOF'
#!/bin/bash
set -euo pipefail

sudo chown -R ec2-user:ec2-user /opt/todo-app
cd /opt/todo-app

git fetch origin
git reset --hard origin/main

/opt/todo-app/fetch-secrets.sh

export DB_USER=todo_user
export DB_NAME=todo_app_aws_ec2_db
export DB_PASSWORD=$(cat /tmp/db_password.txt)
export DB_HOST=$(cat /tmp/db_host.txt)
export DB_PORT=$(cat /tmp/db_port.txt)
CURRENT_IMAGE=$(docker inspect --format '{{.Config.Image}}' todo-app-backend)
export ECR_REPOSITORY="${CURRENT_IMAGE#public.ecr.aws/}"
export ECR_REPOSITORY="${ECR_REPOSITORY%%/*}"
export BACKEND_IMAGE_TAG=__ROLLBACK_TAG__

docker compose -f docker-compose.yml -f docker-compose.prod.yml pull
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --remove-orphans --force-recreate

sleep 10
docker compose -f docker-compose.yml -f docker-compose.prod.yml ps

curl -f http://localhost:8080/health || exit 1
curl -f http://localhost:8080/api/tasks || exit 1

echo "Rollback successful on $(hostname)!"
SCRIPT_EOF
    )
    rollback_script="${rollback_script//__ROLLBACK_TAG__/$PREVIOUS_TAG}"

    local command_output=$(aws_retry ssm send-command \
        --instance-ids "${INSTANCE_IDS[@]}" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$rollback_script\"]" \
        --timeout-seconds 600 \
        --region "$AWS_REGION" \
        --output json)

    local command_id=$(echo "$command_output" | jq -r '.Command.CommandId')
    log "SSM Command ID: $command_id"

    wait_for_ssm_command "$command_id" 600

    # Verify each instance
    for instance_id in "${INSTANCE_IDS[@]}"; do
        local output=$(aws_retry ssm list-command-invocations \
            --command-id "$command_id" \
            --instance-id "$instance_id" \
            --details \
            --query "CommandInvocations[0].CommandPlugins[0].Output" \
            --output text \
            --region "$AWS_REGION")

        if echo "$output" | grep -q "Rollback successful"; then
            log "Instance $instance_id: Rollback successful ✅"
        else
            error "Instance $instance_id: Rollback failed"
            exit 1
        fi
    done

    # ALB accepts traffic from CloudFront only.
    log "Verifying rollback via CloudFront..."
    if wait_for_http "$CLOUDFRONT_URL/api/tasks" 60 5 200; then
        log "CloudFront API health check passed ✅"
    else
        error "CloudFront API health check failed after rollback"
        exit 1
    fi

    # Update SSM record
    put_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" "$PREVIOUS_TAG" "String" \
        "Rolled back on $(date -u +%Y-%m-%dT%H:%M:%SZ) by $ROLLBACK_ID"

    send_notification "🔄 *Rollback Completed*\nEnvironment: $ENVIRONMENT\nRolled back to: $PREVIOUS_TAG\nRollback ID: $ROLLBACK_ID\nAPI: $CLOUDFRONT_URL/api" "#ffaa00"

    log "=========================================="
    log "Rollback completed successfully! 🎉"
    log "Environment: $ENVIRONMENT"
    log "Rolled back to: $PREVIOUS_TAG"
    log "=========================================="
}

main "$@"