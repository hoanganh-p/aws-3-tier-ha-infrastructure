#!/bin/bash
# deploy.sh - Production-grade deployment with automatic rollback
# Usage: ./deploy.sh [environment] [image_tag] [--dry-run]
#
# Environment variables:
#   AWS_REGION (default: us-east-1)
#   ECR_REPOSITORY (default: from Terraform output)
#   SLACK_WEBHOOK_URL (optional, for notifications)
#   DEBUG (set to "true" for debug output)

set -euo pipefail

# Configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"
readonly DEFAULT_ECR_REGISTRY="public.ecr.aws"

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
  environment    Deployment environment (production, staging) [default: production]
  image_tag      Docker image tag to deploy [default: latest]

Options:
  --dry-run      Simulate deployment without making changes
  --help, -h     Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
  ECR_REPOSITORY      ECR repository ID (e.g., j1e7s5i4)
  SLACK_WEBHOOK_URL   Webhook for deployment notifications
  DEBUG               Set to "true" for debug output

Examples:
  $0 production v1.2.3
  $0 staging latest --dry-run
  ECR_REPOSITORY=abc123 $0 production sha-abc123
EOF
            exit 0
            ;;
    esac
done

# Source utility functions (defines colors and logging functions)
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
INSTANCE_ID=""
INSTANCE_IP=""
SSM_COMMAND_ID=""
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

        # Run rollback script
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

# Logging functions
log() { echo -e "${GREEN}[$(date '+%H:%M:%S')]${NC} $*"; }
warn() { echo -e "${YELLOW}[$(date '+%H:%M:%S')] WARNING:${NC} $*" >&2; }
error() { echo -e "${RED}[$(date '+%H:%M:%S')] ERROR:${NC} $*" >&2; }
debug() { [[ "${DEBUG:-false}" == "true" ]] && echo -e "${BLUE}[$(date '+%H:%M:%S')] DEBUG:${NC} $*" >&2; }

# Validate prerequisites
validate_prerequisites() {
    log "Validating prerequisites..."

    # Check AWS CLI
    if ! command -v aws &>/dev/null; then
        error "AWS CLI not found. Please install AWS CLI v2."
        return 1
    fi

    # Check AWS credentials
    if ! aws sts get-caller-identity &>/dev/null; then
        error "AWS credentials not configured. Run 'aws configure' or set up IAM role."
        return 1
    fi

    # Check jq
    if ! command -v jq &>/dev/null; then
        error "jq not found. Please install jq for JSON parsing."
        return 1
    fi

    # Check curl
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

    # Set defaults if not in Terraform outputs
    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"
    export ECR_REPOSITORY="${ECR_REPOSITORY:-${TF_ECR_REPOSITORY_ID:-j1e7s5i4}}"
    export ECR_REGISTRY="${ECR_REGISTRY:-$DEFAULT_ECR_REGISTRY}"

    # Construct full ECR image URI
    export BACKEND_IMAGE="${ECR_REGISTRY}/${ECR_REPOSITORY}/todo-app-backend:${IMAGE_TAG}"
    export FRONTEND_IMAGE="${ECR_REGISTRY}/${ECR_REPOSITORY}/todo-app-frontend:${IMAGE_TAG}"

    debug "AWS_REGION=$AWS_REGION"
    debug "ECR_REPOSITORY=$ECR_REPOSITORY"
    debug "BACKEND_IMAGE=$BACKEND_IMAGE"
    debug "FRONTEND_IMAGE=$FRONTEND_IMAGE"
}

# Get current deployment info for rollback
get_current_deployment() {
    log "Fetching current deployment info..."

    # Try to get from SSM Parameter Store
    PREVIOUS_IMAGE_TAG=$(get_ssm_param "/todo-app/${ENVIRONMENT}/current-image-tag" false 2>/dev/null || echo "")

    if [[ -z "$PREVIOUS_IMAGE_TAG" || "$PREVIOUS_IMAGE_TAG" == "None" ]]; then
        warn "No previous deployment tag found in SSM"
        PREVIOUS_IMAGE_TAG=""
    else
        log "Current deployment tag: $PREVIOUS_IMAGE_TAG"
    fi

    # Get instance ID and IP from Terraform outputs
    INSTANCE_ID="${TF_INSTANCE_ID:-}"
    INSTANCE_IP="${TF_INSTANCE_PUBLIC_IP:-}"

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        # Fallback: query EC2 directly
        INSTANCE_ID=$(get_instance_id "TodoApp*" "running")
        if [[ -n "$INSTANCE_ID" && "$INSTANCE_ID" != "None" ]]; then
            INSTANCE_IP=$(get_instance_ip "$INSTANCE_ID")
        fi
    fi

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        error "Could not find running EC2 instance"
        return 1
    fi

    log "Target instance: $INSTANCE_ID ($INSTANCE_IP)"
}

# Validate ECR images exist
validate_ecr_images() {
    log "Validating ECR images exist..."

    local backend_repo="${ECR_REPOSITORY}/todo-app-backend"
    local frontend_repo="${ECR_REPOSITORY}/todo-app-frontend"

    if ! ecr_image_exists "$backend_repo" "$IMAGE_TAG"; then
        error "Backend image not found in ECR: $BACKEND_IMAGE"
        return 1
    fi

    if ! ecr_image_exists "$frontend_repo" "$IMAGE_TAG"; then
        error "Frontend image not found in ECR: $FRONTEND_IMAGE"
        return 1
    fi

    log "ECR images validated"
}

# Run pre-deployment health checks
pre_deploy_health_check() {
    log "Running pre-deployment health checks..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Skipping pre-deploy health checks"
        return 0
    fi

    # Check if instance is reachable via SSM
    local ping_status=$(aws_retry ssm describe-instance-information \
        --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
        --query "InstanceInformationList[0].PingStatus" \
        --output text 2>/dev/null || echo "NotFound")

    if [[ "$ping_status" != "Online" ]]; then
        error "SSM agent not online on instance (status: $ping_status)"
        return 1
    fi

    # Check current application health
    if ! wait_for_http "http://$INSTANCE_IP/" 30 5 200; then
        warn "Current application not healthy, but continuing with deployment"
    fi

    log "Pre-deployment checks passed"
}

# Deploy via SSM Run Command (no SSH required!)
deploy_via_ssm() {
    log "Deploying via SSM Run Command..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Would send SSM command to deploy $IMAGE_TAG"
        return 0
    fi

    # Build the deployment script to run on the instance
    local deploy_script=$(cat <<'SCRIPT_EOF'
#!/bin/bash
set -euo pipefail

# Fix ownership
sudo chown -R ec2-user:ec2-user /opt/todo-app

cd /opt/todo-app

# Clone repo on first deploy
if [ ! -d .git ]; then
    git clone https://github.com/hoanganh-p/todo-app-aws-ec2.git .
else
    git fetch origin
    git reset --hard origin/main
fi

# Fetch secrets from SSM
/opt/todo-app/fetch-secrets.sh

# Export environment variables
source /tmp/db_password.txt
export DB_USER=todo_user
export DB_NAME=todo_app_aws_ec2_db
export DB_PASSWORD=$(cat /tmp/db_password.txt)
export REACT_APP_API_URL=/api
export ECR_REPOSITORY=${ECR_REPOSITORY}

# Pull new images
docker compose -f docker-compose.prod.yml pull

# Deploy with zero-downtime (recreate containers)
docker compose -f docker-compose.prod.yml up -d --remove-orphans --force-recreate

# Wait for health checks
sleep 10

# Verify deployment
docker compose -f docker-compose.prod.yml ps

# Health checks
curl -f http://localhost/ || exit 1
curl -f http://localhost/api/tasks || exit 1

echo "Deployment successful!"
SCRIPT_EOF
    )

    # Send command via SSM
    local command_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$deploy_script\"]" \
        --timeout-seconds 600 \
        --output json)

    SSM_COMMAND_ID=$(echo "$command_output" | jq -r '.Command.CommandId')
    log "SSM Command ID: $SSM_COMMAND_ID"

    # Wait for command to complete
    wait_for_ssm_command "$SSM_COMMAND_ID" 600

    # Get command output for verification
    local cmd_output=$(aws_retry ssm list-command-invocations \
        --command-id "$SSM_COMMAND_ID" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    debug "SSM Command output:\n$cmd_output"

    if echo "$cmd_output" | grep -q "Deployment successful!"; then
        log "Deployment completed successfully on instance"
    else
        error "Deployment script did not report success"
        return 1
    fi
}

# Run post-deployment health checks
post_deploy_health_check() {
    log "Running post-deployment health checks..."

    if [[ "$DRY_RUN" == "true" ]]; then
        log "[DRY RUN] Skipping post-deploy health checks"
        return 0
    fi

    # Wait a bit for containers to fully start
    sleep 5

    # Check HTTP endpoints
    if ! wait_for_http "http://$INSTANCE_IP/" 60 5 200; then
        error "Frontend health check failed"
        return 1
    fi

    if ! wait_for_http "http://$INSTANCE_IP/api/tasks" 60 5 200; then
        error "Backend API health check failed"
        return 1
    fi

    # Verify container status via SSM
    local check_script="cd /opt/todo-app && docker compose -f docker-compose.prod.yml ps --format json"
    local check_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$check_script\"]" \
        --timeout-seconds 60 \
        --output json)

    local check_command_id=$(echo "$check_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$check_command_id" 60

    local containers_json=$(aws_retry ssm list-command-invocations \
        --command-id "$check_command_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    debug "Container status:\n$containers_json"

    # Check all containers are running
    local running_count=$(echo "$containers_json" | jq -r 'select(.State=="running") | .Names' | wc -l)
    local total_count=$(echo "$containers_json" | jq -r '.Names' | wc -l)

    if [[ $running_count -eq $total_count && $total_count -gt 0 ]]; then
        log "All $total_count containers are running"
    else
        error "Not all containers are running ($running_count/$total_count)"
        return 1
    fi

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
            message="${emoji} *Deployment Successful*\nEnvironment: $env\nImage Tag: $tag\nDeployment ID: $deployment_id\nInstance: $INSTANCE_ID ($INSTANCE_IP)"
            ;;
        failed)
            emoji="🚨"
            color="#ff0000"
            message="${emoji} *Deployment Failed*\nEnvironment: $env\nImage Tag: $tag\nDeployment ID: $deployment_id\nInstance: $INSTANCE_ID ($INSTANCE_IP)"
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
    get_current_deployment
    validate_ecr_images
    pre_deploy_health_check
    deploy_via_ssm
    post_deploy_health_check
    update_deployment_record
    notify_deployment "success" "$ENVIRONMENT" "$IMAGE_TAG" "$DEPLOYMENT_ID"

    log "=========================================="
    log "Deployment completed successfully! 🎉"
    log "Environment: $ENVIRONMENT"
    log "Image Tag: $IMAGE_TAG"
    log "Instance: http://$INSTANCE_IP"
    log "=========================================="
}

# Run main function
main "$@"