#!/bin/bash
# deploy.sh - Deploy to ASG via SSM (ALB + ASG Architecture)
# Usage: ./deploy.sh [environment] [image_tag] [--dry-run]
#
# Environment variables:
#   AWS_REGION (default: us-east-1)
#   ECR_REPOSITORY (default: from Terraform output)
#   SLACK_WEBHOOK_URL (optional, for notifications)
#   DEBUG (set to "true" for debug output)

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"
readonly DEFAULT_ECR_REGISTRY="public.ecr.aws"
REPOSITORY_URL="$(git -C "$PROJECT_ROOT" remote get-url origin 2>/dev/null || true)"
REPOSITORY_PATH="${REPOSITORY_URL#https://github.com/}"
REPOSITORY_PATH="${REPOSITORY_PATH#git@github.com:}"
REPOSITORY_PATH="${REPOSITORY_PATH%.git}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-$REPOSITORY_PATH}"

# Default values
ENVIRONMENT="${1:-production}"
IMAGE_TAG="${2:-latest}"
DRY_RUN=false

# Parse arguments
for arg in "$@"; do
    case $arg in
        --dry-run) DRY_RUN=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [image_tag] [options]

Arguments:
  environment    Deployment environment (production, development) [default: production]
  image_tag      Docker image tag to deploy [default: latest]

Options:
  --dry-run      Simulate deployment without making changes
  --help, -h     Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
  ECR_REPOSITORY      ECR Public registry alias used in image URLs
  ECR_PUBLIC_REGISTRY_ID AWS account ID that owns the ECR Public repository
  SLACK_WEBHOOK_URL   Webhook for deployment notifications
  DEBUG               Set to "true" for debug output

Examples:
  $0 production v1.2.3
  $0 development latest --dry-run
  ECR_REPOSITORY=abc123 $0 production sha-abc123
EOF
            exit 0
            ;;
    esac
done

# Source utility functions
source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/wait-for.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

# Use log_info, log_warn, log_error, log_debug from aws-helpers.sh
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { log_debug "$@"; }

# Deployment state tracking
DEPLOYMENT_ID="deploy-$(date +%Y%m%d-%H%M%S)-$$"
PREVIOUS_IMAGE_TAG=""
ASG_NAME=""
ALB_DNS=""
CLOUDFRONT_URL=""
INSTANCE_IDS=()
ROLLBACK_TRIGGERED=false

# Cleanup function for rollback on failure
cleanup_on_failure() {
    local exit_code=$?

    if [[ $exit_code -eq 0 ]]; then
        return 0
    fi

    if [[ "$ROLLBACK_TRIGGERED" == "true" ]]; then
        log_warn "Rollback already attempted, not retrying"
        return $exit_code
    fi

    if [[ -n "$PREVIOUS_IMAGE_TAG" && "$PREVIOUS_IMAGE_TAG" != "None" && "$PREVIOUS_IMAGE_TAG" != "" ]]; then
        log_error "Deployment failed! Initiating automatic rollback to $PREVIOUS_IMAGE_TAG"
        ROLLBACK_TRIGGERED=true

        if "$SCRIPT_DIR/rollback.sh" "$ENVIRONMENT" "$PREVIOUS_IMAGE_TAG" --force; then
            log_info "Rollback completed successfully"
            send_notification "🔄 *Rollback Successful*\nEnvironment: $ENVIRONMENT\nRolled back to: $PREVIOUS_IMAGE_TAG\nDeployment ID: $DEPLOYMENT_ID" "#ffaa00"
        else
            log_error "Rollback failed! Manual intervention required."
            send_notification "🚨 *Rollback Failed*\nEnvironment: $ENVIRONMENT\nPrevious tag: $PREVIOUS_IMAGE_TAG\nDeployment ID: $DEPLOYMENT_ID\n*MANUAL INTERVENTION REQUIRED*" "#ff0000"
        fi
    else
        log_error "Deployment failed! No previous version to rollback to."
        send_notification "🚨 *Deployment Failed - No Rollback Available*\nEnvironment: $ENVIRONMENT\nFailed tag: $IMAGE_TAG\nDeployment ID: $DEPLOYMENT_ID" "#ff0000"
    fi
}

trap cleanup_on_failure EXIT

# Validate prerequisites
validate_prerequisites() {
    log "Validating prerequisites..."

    if ! command -v aws &>/dev/null; then
        error "AWS CLI not found. Please install AWS CLI v2."
        return 1
    fi

    if ! aws sts get-caller-identity &>/dev/null; then
        error "AWS credentials not configured. Run 'aws configure' or set up IAM role."
        return 1
    fi

    if ! command -v jq &>/dev/null; then
        error "jq not found. Please install jq for JSON parsing."
        return 1
    fi

    if ! command -v curl &>/dev/null; then
        error "curl not found."
        return 1
    fi

    log "Prerequisites validated"
}

# Load configuration from Terraform outputs
load_terraform_config() {
    log "Loading Terraform configuration..."

    parse_tf_outputs "$TERRAFORM_DIR" "TF_"

    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"
    export ECR_REPOSITORY="${ECR_REPOSITORY:-${TF_ECR_REPOSITORY_ID:-}}"
    if [[ -z "$ECR_REPOSITORY" ]]; then
        error "ECR_REPOSITORY is required (set it in the environment or Terraform)"
        return 1
    fi
    if [[ -z "${ECR_PUBLIC_REGISTRY_ID:-}" ]]; then
        error "ECR_PUBLIC_REGISTRY_ID is required to validate ECR Public images"
        return 1
    fi
    if [[ ! "$ECR_REPOSITORY" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        error "ECR_REPOSITORY contains unsupported characters"
        return 1
    fi
    if [[ ! "$IMAGE_TAG" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        error "Image tag contains unsupported characters"
        return 1
    fi
    if [[ ! "$GITHUB_REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
        error "GITHUB_REPOSITORY must be in owner/repository format"
        return 1
    fi
    export ECR_REGISTRY="${ECR_REGISTRY:-$DEFAULT_ECR_REGISTRY}"

    # New architecture outputs
    ASG_NAME="${TF_ASG_NAME:-}"
    ALB_DNS="${TF_ALB_DNS_NAME:-}"
    CLOUDFRONT_URL="${TF_CLOUDFRONT_DISTRIBUTION_URL:-}"

    # Construct full ECR image URI
    export BACKEND_IMAGE="${ECR_REGISTRY}/${ECR_REPOSITORY}/todo-app-backend:${IMAGE_TAG}"

    debug "AWS_REGION=$AWS_REGION"
    debug "ECR_REPOSITORY=$ECR_REPOSITORY"
    debug "ASG_NAME=$ASG_NAME"
    debug "ALB_DNS=$ALB_DNS"
    debug "BACKEND_IMAGE=$BACKEND_IMAGE"

    if [[ -z "$ASG_NAME" || "$ASG_NAME" == "None" ]]; then
        error "ASG name not found in Terraform outputs. Run 'terraform apply' first."
        return 1
    fi

    if [[ -z "$ALB_DNS" || "$ALB_DNS" == "None" ]]; then
        error "ALB DNS name not found in Terraform outputs."
        return 1
    fi

    if [[ -z "$CLOUDFRONT_URL" || "$CLOUDFRONT_URL" == "None" ]]; then
        error "CloudFront URL not found in Terraform outputs."
        return 1
    fi
}

# Get ASG instance IDs
get_asg_instances() {
    log "Fetching ASG instances..."

    local instance_ids_json
    instance_ids_json=$(aws autoscaling describe-auto-scaling-groups \
        --auto-scaling-group-names "$ASG_NAME" \
        --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId" \
        --output json \
        --region "$AWS_REGION")

    INSTANCE_IDS=($(echo "$instance_ids_json" | jq -r '.[]'))

    if [[ ${#INSTANCE_IDS[@]} -eq 0 ]]; then
        error "No InService instances found in ASG: $ASG_NAME"
        return 1
    fi

    log "Found ${#INSTANCE_IDS[@]} InService instance(s): ${INSTANCE_IDS[*]}"
}

# Get previous deployment tag for rollback
get_previous_deployment() {
    log "Fetching previous deployment tag..."

    PREVIOUS_IMAGE_TAG=$(get_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" false 2>/dev/null || echo "")

    if [[ -z "$PREVIOUS_IMAGE_TAG" || "$PREVIOUS_IMAGE_TAG" == "None" ]]; then
        warn "No previous deployment tag found in SSM"
        PREVIOUS_IMAGE_TAG=""
    else
        log "Current deployment tag: $PREVIOUS_IMAGE_TAG"
    fi
}

# Validate ECR image exists
validate_ecr_image() {
    log "Validating ECR image exists..."

    local repo="todo-app-backend"

    if ! ecr_image_exists "$repo" "$IMAGE_TAG"; then
        error "Backend image not found in ECR: $BACKEND_IMAGE"
        return 1
    fi

    log "ECR image validated: $BACKEND_IMAGE"
}

# Run pre-deployment health checks via ALB
pre_deploy_health_check() {
    log "Running pre-deployment API health check via CloudFront..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Skipping pre-deploy health checks"
        return 0
    fi

    # Check ALB health endpoint
    if ! wait_for_http "$CLOUDFRONT_URL/api/tasks" 30 5 200; then
        warn "Current application not healthy via CloudFront, but continuing with deployment"
    fi

    # Check SSM agent on all instances
    for instance_id in "${INSTANCE_IDS[@]}"; do
        local ping_status=$(aws_retry ssm describe-instance-information \
            --filters "Key=InstanceIds,Values=$instance_id" \
            --query "InstanceInformationList[0].PingStatus" \
            --output text \
            --region "$AWS_REGION" 2>/dev/null || echo "NotFound")

        if [[ "$ping_status" != "Online" ]]; then
            error "SSM agent not online on instance $instance_id (status: $ping_status)"
            return 1
        fi
    done

    log "Pre-deployment checks passed"
}

# Deploy via SSM Run Command to all ASG instances
deploy_via_ssm() {
    log "Deploying via SSM Run Command to ${#INSTANCE_IDS[@]} instance(s)..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Would send SSM command to deploy $IMAGE_TAG to instances: ${INSTANCE_IDS[*]}"
        return 0
    fi

    # Build the deployment script to run on each instance
    local deploy_script=$(cat <<'SCRIPT_EOF'
#!/bin/bash
set -euo pipefail

# Fix ownership
sudo chown -R ec2-user:ec2-user /opt/todo-app

cd /opt/todo-app

# Clone repo on first deploy
if [ ! -d .git ]; then
    git clone https://github.com/__GITHUB_REPOSITORY__.git .
else
    git fetch origin
    git reset --hard origin/main
fi

# Fetch secrets from SSM
/opt/todo-app/fetch-secrets.sh

# Export environment variables
export DB_USER=todo_user
export DB_NAME=todo_app_aws_ec2_db
export DB_PASSWORD=$(cat /tmp/db_password.txt)
export DB_HOST=$(cat /tmp/db_host.txt)
export DB_PORT=$(cat /tmp/db_port.txt)
export ECR_REPOSITORY=__ECR_REPOSITORY__
export BACKEND_IMAGE_TAG=__IMAGE_TAG__

# Pull new images
docker compose -f docker-compose.yml -f docker-compose.prod.yml pull

# Deploy with zero-downtime (recreate containers)
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --remove-orphans --force-recreate

# Wait for health checks
sleep 10

# Verify deployment
docker compose -f docker-compose.yml -f docker-compose.prod.yml ps

# Health checks - backend on port 8080
curl -f http://localhost:8080/health || exit 1
curl -f http://localhost:8080/api/tasks || exit 1

echo "Deployment successful on $(hostname)!"
SCRIPT_EOF
    )
    deploy_script="${deploy_script//__GITHUB_REPOSITORY__/$GITHUB_REPOSITORY}"
    deploy_script="${deploy_script//__ECR_REPOSITORY__/$ECR_REPOSITORY}"
    deploy_script="${deploy_script//__IMAGE_TAG__/$IMAGE_TAG}"

    # Send command via SSM to all instances
    local instance_ids_json=$(printf '"%s",' "${INSTANCE_IDS[@]}" | sed 's/,$//')
    local command_output=$(aws_retry ssm send-command \
        --instance-ids "${INSTANCE_IDS[@]}" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$deploy_script\"]" \
        --timeout-seconds 600 \
        --region "$AWS_REGION" \
        --output json)

    SSM_COMMAND_ID=$(echo "$command_output" | jq -r '.Command.CommandId')
    log "SSM Command ID: $SSM_COMMAND_ID"

    # Wait for command to complete on all instances
    wait_for_ssm_command "$SSM_COMMAND_ID" 600

    # Verify each instance
    for instance_id in "${INSTANCE_IDS[@]}"; do
        local cmd_output=$(aws_retry ssm list-command-invocations \
            --command-id "$SSM_COMMAND_ID" \
            --instance-id "$instance_id" \
            --details \
            --query "CommandInvocations[0].CommandPlugins[0].Output" \
            --output text \
            --region "$AWS_REGION")

        debug "Instance $instance_id output:\n$cmd_output"

        if echo "$cmd_output" | grep -q "Deployment successful"; then
            log "Instance $instance_id: Deployment successful ✅"
        else
            error "Instance $instance_id: Deployment failed"
            return 1
        fi
    done
}

# Run post-deployment health checks via ALB
post_deploy_health_check() {
    log "Running post-deployment health checks via ALB..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Skipping post-deploy health checks"
        return 0
    fi

    # Wait for containers to fully start
    sleep 5

    # Check backend health via ALB
    if ! wait_for_http "$CLOUDFRONT_URL/api/tasks" 60 5 200; then
        error "Backend API health check failed via CloudFront"
        return 1
    fi

    # Verify container status on all instances via SSM
    local check_script="cd /opt/todo-app && docker compose -f docker-compose.yml -f docker-compose.prod.yml ps --format json"
    local check_output=$(aws_retry ssm send-command \
        --instance-ids "${INSTANCE_IDS[@]}" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$check_script\"]" \
        --timeout-seconds 60 \
        --region "$AWS_REGION" \
        --output json)

    local check_command_id=$(echo "$check_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$check_command_id" 60

    # Check each instance
    for instance_id in "${INSTANCE_IDS[@]}"; do
        local containers_json=$(aws_retry ssm list-command-invocations \
            --command-id "$check_command_id" \
            --instance-id "$instance_id" \
            --details \
            --query "CommandInvocations[0].CommandPlugins[0].Output" \
            --output text \
            --region "$AWS_REGION")

        debug "Instance $instance_id containers:\n$containers_json"

        # Check all containers are running
        local running_count=$(echo "$containers_json" | jq -r 'select(.State=="running") | .Names' 2>/dev/null | wc -l)
        local total_count=$(echo "$containers_json" | jq -r '.Names' 2>/dev/null | wc -l)

        if [[ $running_count -eq $total_count && $total_count -gt 0 ]]; then
            log "Instance $instance_id: All $total_count containers running ✅"
        else
            error "Instance $instance_id: Not all containers running ($running_count/$total_count)"
            return 1
        fi
    done

    log "Post-deployment health checks passed"
}

# Update deployment record in SSM
update_deployment_record() {
    log "Updating deployment record..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Would update SSM parameter with tag: $IMAGE_TAG"
        return 0
    fi

    put_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" "$IMAGE_TAG" "String" \
        "Deployed on $(date -u +%Y-%m-%dT%H:%M:%SZ) by $DEPLOYMENT_ID"

    put_ssm_param "/todo-app/${ENVIRONMENT}/last-deployment-id" "$DEPLOYMENT_ID" "String" \
        "Last deployment ID"

    put_ssm_param "/todo-app/${ENVIRONMENT}/deployment-history" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ) $IMAGE_TAG $DEPLOYMENT_ID" "StringList" \
        "Deployment history (newest first)"

    log "Deployment record updated"
}

# Send deployment notification
notify_deployment() {
    local status="$1"
    local env="$2"
    local tag="$3"
    local deployment_id="$4"

    local emoji color message
    case "$status" in
        success)
            emoji="✅"
            color="#36a64f"
            message="${emoji} *Deployment Successful*\nEnvironment: $env\nImage Tag: $tag\nDeployment ID: $deployment_id\nASG: $ASG_NAME\nAPI: $CLOUDFRONT_URL/api"
            ;;
        failed)
            emoji="🚨"
            color="#ff0000"
            message="${emoji} *Deployment Failed*\nEnvironment: $env\nImage Tag: $tag\nDeployment ID: $deployment_id\nASG: $ASG_NAME\nAPI: $CLOUDFRONT_URL/api"
            ;;
        *)
            emoji="ℹ️"
            color="#36a64f"
            message="${emoji} *Deployment $status*\nEnvironment: $env\nImage Tag: $tag\nDeployment ID: $deployment_id"
            ;;
    esac

    send_notification "$message" "$color"
}

# Main deployment flow
main() {
    log "=========================================="
    log "Starting deployment: $DEPLOYMENT_ID"
    log "Environment: $ENVIRONMENT"
    log "Image Tag: $IMAGE_TAG"
    log "Dry Run: $DRY_RUN"
    log "=========================================="

    validate_prerequisites
    load_terraform_config
    get_asg_instances
    get_previous_deployment
    validate_ecr_image
    pre_deploy_health_check
    deploy_via_ssm
    post_deploy_health_check
    update_deployment_record
    notify_deployment "success" "$ENVIRONMENT" "$IMAGE_TAG" "$DEPLOYMENT_ID"

    log "=========================================="
    log "Deployment completed successfully! 🎉"
    log "Environment: $ENVIRONMENT"
    log "Image Tag: $IMAGE_TAG"
    log "API Endpoint: $CLOUDFRONT_URL/api"
    log "=========================================="
}

main "$@"