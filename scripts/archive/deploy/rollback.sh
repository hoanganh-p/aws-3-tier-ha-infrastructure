#!/bin/bash
# rollback.sh - Quick rollback to previous deployment
# Usage: ./rollback.sh [environment] [image_tag] [--force]
#
# If image_tag not provided, reads from SSM Parameter Store

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

ENVIRONMENT="${1:-production}"
TARGET_TAG="${2:-}"
FORCE=false

for arg in "$@"; do
    case $arg in
        --force) FORCE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [image_tag] [options]

Arguments:
  environment    Deployment environment (production, staging) [default: production]
  image_tag      Docker image tag to rollback to (optional, reads from SSM if not provided)

Options:
  --force        Skip confirmation prompt
  --help, -h     Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
  ECR_REPOSITORY      ECR repository ID
  SLACK_WEBHOOK_URL   Webhook for notifications
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/wait-for.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

# Use log_info, log_warn, log_error from aws-helpers.sh
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }

main() {
    log "=========================================="
    log "Starting rollback"
    log "Environment: $ENVIRONMENT"
    log "=========================================="

    # Load Terraform config
    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-us-east-1}"
    export ECR_REPOSITORY="${ECR_REPOSITORY:-${TF_ECR_REPOSITORY_ID:-j1e7s5i4}}"

    # Get instance info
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

    # Determine target tag
    if [[ -z "$TARGET_TAG" ]]; then
        TARGET_TAG=$(get_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" false 2>/dev/null || echo "")

        # Get previous tag from history
        if [[ -n "$TARGET_TAG" && "$TARGET_TAG" != "None" ]]; then
            local history=$(get_ssm_param "/todo-app/${ENVIRONMENT}/deployment-history" false 2>/dev/null || echo "")
            # Get second entry (previous deployment)
            TARGET_TAG=$(echo "$history" | tr ',' '\n' | sed -n '2p' | awk '{print $2}')
        fi
    fi

    if [[ -z "$TARGET_TAG" || "$TARGET_TAG" == "None" ]]; then
        error "No rollback target specified and no previous deployment found in SSM"
        exit 1
    fi

    log "Rollback target: $TARGET_TAG"
    log "Target instance: $INSTANCE_ID ($INSTANCE_IP)"

    # Confirm unless --force
    if [[ "$FORCE" != "true" ]]; then
        read -p "Confirm rollback to $TARGET_TAG? (y/N) " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log "Rollback cancelled"
            exit 0
        fi
    fi

    # Validate target image exists
    if ! ecr_image_exists "${ECR_REPOSITORY}/todo-app-backend" "$TARGET_TAG"; then
        error "Backend image not found in ECR for tag: $TARGET_TAG"
        exit 1
    fi

    if ! ecr_image_exists "${ECR_REPOSITORY}/todo-app-frontend" "$TARGET_TAG"; then
        error "Frontend image not found in ECR for tag: $TARGET_TAG"
        exit 1
    fi

    # Execute rollback via SSM
    log "Executing rollback via SSM..."

    local rollback_script=$(cat <<'SCRIPT_EOF'
#!/bin/bash
set -euo pipefail

sudo chown -R ec2-user:ec2-user /opt/todo-app
cd /opt/todo-app

# Fetch secrets
/opt/todo-app/fetch-secrets.sh

source /tmp/db_password.txt
export DB_USER=todo_user
export DB_NAME=todo_app_aws_ec2_db
export DB_PASSWORD=$(cat /tmp/db_password.txt)
export REACT_APP_API_URL=/api
export ECR_REPOSITORY=${ECR_REPOSITORY}

# Pull target images
docker compose -f docker-compose.prod.yml pull

# Deploy target version
docker compose -f docker-compose.prod.yml up -d --remove-orphans --force-recreate

sleep 10

docker compose -f docker-compose.prod.yml ps

curl -f http://localhost/ || exit 1
curl -f http://localhost/api/tasks || exit 1

echo "Rollback successful!"
SCRIPT_EOF
    )

    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$rollback_script\"]" \
        --timeout-seconds 600 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 600

    # Verify
    if ! wait_for_http "http://$INSTANCE_IP/" 60 5 200; then
        error "Frontend health check failed after rollback"
        exit 1
    fi

    if ! wait_for_http "http://$INSTANCE_IP/api/tasks" 60 5 200; then
        error "Backend API health check failed after rollback"
        exit 1
    fi

    # Update SSM record
    put_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" "$TARGET_TAG" "String" \
        "Rolled back on $(date -u +%Y-%m-%dT%H:%M:%SZ)"

    put_ssm_param "/todo-app/${ENVIRONMENT}/last-rollback" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ) $TARGET_TAG" "String" \
        "Last rollback timestamp and tag"

    log "=========================================="
    log "Rollback completed successfully! 🎉"
    log "Rolled back to: $TARGET_TAG"
    log "Instance: http://$INSTANCE_IP"
    log "=========================================="

    send_notification "🔄 *Rollback Completed*\nEnvironment: $ENVIRONMENT\nRolled back to: $TARGET_TAG\nInstance: $INSTANCE_ID ($INSTANCE_IP)" "#ffaa00"
}

main "$@"