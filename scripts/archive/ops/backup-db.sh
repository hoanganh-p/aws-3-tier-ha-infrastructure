#!/bin/bash
# backup-db.sh - Backup PostgreSQL database to S3
# Usage: ./backup-db.sh [--retention-days N] [--verbose]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

RETENTION_DAYS=30
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --retention-days) RETENTION_DAYS="${2:-30}"; shift ;;
        --verbose|-v) VERBOSE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [options]

Options:
  --retention-days N  Retention period in days [default: 30]
  --verbose, -v       Verbose output
  --help, -h          Show this help message

Environment Variables:
  AWS_REGION          AWS region
  BACKUP_BUCKET       S3 bucket for backups (auto-detected if not set)
  SLACK_WEBHOOK_URL   Webhook for notifications
EOF
            exit 0
            ;;
    esac
done

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

# Use log_info, log_warn, log_error, log_debug from aws-helpers.sh
log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { [[ "$VERBOSE" == "true" ]] && log_debug "$@"; }

BACKUP_TIMESTAMP=$(date -u +%Y%m%d-%H%M%S)
BACKUP_FILE="todo-app-db-backup-${BACKUP_TIMESTAMP}.sql.gz"

main() {
    log "=========================================="
    log "Database Backup"
    log "Timestamp: $BACKUP_TIMESTAMP"
    log "=========================================="

    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-us-east-1}"

    # Get instance ID
    INSTANCE_ID="${TF_INSTANCE_ID:-}"
    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        INSTANCE_ID=$(get_instance_id "TodoApp*" "running")
    fi

    if [[ -z "$INSTANCE_ID" || "$INSTANCE_ID" == "None" ]]; then
        error "Could not find running EC2 instance"
        exit 1
    fi

    # Get or create backup bucket
    BACKUP_BUCKET="${BACKUP_BUCKET:-todo-app-backups-$(aws sts get-caller-identity --query Account --output text)}"

    # Check if bucket exists, create if not
    if ! aws_retry s3api head-bucket --bucket "$BACKUP_BUCKET" 2>/dev/null; then
        log "Creating backup bucket: $BACKUP_BUCKET"
        aws_retry s3api create-bucket --bucket "$BACKUP_BUCKET" --region "$AWS_REGION"
        aws_retry s3api put-bucket-versioning --bucket "$BACKUP_BUCKET" --versioning-configuration Status=Enabled
        aws_retry s3api put-bucket-lifecycle-configuration --bucket "$BACKUP_BUCKET" --lifecycle-configuration "{
            Rules: [{
                ID: 'ExpireOldBackups',
                Status: 'Enabled',
                Expiration: { Days: $RETENTION_DAYS },
                Filter: { Prefix: 'db-backups/' }
            }]
        }"
    fi

    # Fetch DB password
    log "Fetching database credentials..."
    DB_PASSWORD=$(get_ssm_param "/todo-app/db/password" true)
    DB_NAME=$(get_ssm_param "/todo-app/db/name" false)
    DB_USER="todo_user"

    # Create backup script to run on instance
    local backup_script=$(cat <<SCRIPT_EOF
#!/bin/bash
set -euo pipefail

# Create dump
export PGPASSWORD='$DB_PASSWORD'
pg_dump -h localhost -U $DB_USER -d $DB_NAME | gzip > /tmp/$BACKUP_FILE

# Verify backup
if [[ -f /tmp/$BACKUP_FILE && -s /tmp/$BACKUP_FILE ]]; then
    echo "Backup created: \$(du -h /tmp/$BACKUP_FILE | cut -f1)"
else
    echo "ERROR: Backup file empty or missing"
    exit 1
fi
SCRIPT_EOF
    )

    log "Running backup on instance..."
    local cmd_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$backup_script\"]" \
        --timeout-seconds 300 \
        --output json)

    local cmd_id=$(echo "$cmd_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$cmd_id" 300

    # Copy backup from instance to S3
    log "Uploading backup to S3..."

    # Use SSM to cat the file and pipe to S3
    local download_script="cat /tmp/$BACKUP_FILE"
    local dl_output=$(aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$download_script\"]" \
        --timeout-seconds 120 \
        --output json)

    local dl_cmd_id=$(echo "$dl_output" | jq -r '.Command.CommandId')
    wait_for_ssm_command "$dl_cmd_id" 120

    local file_content=$(aws_retry ssm list-command-invocations \
        --command-id "$dl_cmd_id" \
        --details \
        --query "CommandInvocations[0].CommandPlugins[0].Output" \
        --output text)

    # Upload to S3
    echo "$file_content" | aws_retry s3 cp - "s3://$BACKUP_BUCKET/db-backups/$BACKUP_FILE" \
        --storage-class STANDARD_IA \
        --metadata "timestamp=$BACKUP_TIMESTAMP,db=$DB_NAME"

    log "Backup uploaded to s3://$BACKUP_BUCKET/db-backups/$BACKUP_FILE"

    # Cleanup old backups (handled by lifecycle policy, but also clean local)
    local cleanup_script="rm -f /tmp/todo-app-db-backup-*.sql.gz"
    aws_retry ssm send-command \
        --instance-ids "$INSTANCE_ID" \
        --document-name "AWS-RunShellScript" \
        --parameters "commands=[\"$cleanup_script\"]" \
        --timeout-seconds 30 >/dev/null

    # Verify backup in S3
    local size=$(aws_retry s3api head-object --bucket "$BACKUP_BUCKET" --key "db-backups/$BACKUP_FILE" --query "ContentLength" --output text)
    log "Backup verified: $(echo "scale=2; $size/1024/1024" | bc) MB"

    send_notification "💾 *Database Backup Completed*\nBucket: $BACKUP_BUCKET\nFile: $BACKUP_FILE\nSize: $(echo "scale=2; $size/1024/1024" | bc) MB\nRetention: $RETENTION_DAYS days" "#36a64f"

    log "=========================================="
    log "Backup completed successfully! 🎉"
    log "Location: s3://$BACKUP_BUCKET/db-backups/$BACKUP_FILE"
    log "=========================================="
}

main "$@"