#!/bin/bash
# backup-db.sh - Create manual RDS snapshot
# Usage: ./backup-db.sh [environment] [snapshot_suffix]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"

ENVIRONMENT="${1:-production}"
SNAPSHOT_SUFFIX="${2:-manual-$(date +%Y%m%d-%H%M%S)}"

source "$SCRIPT_DIR/../utils/aws-helpers.sh"
source "$SCRIPT_DIR/../utils/parse-tf-output.sh"

log() { log_info "$@"; }
warn() { log_warn "$@"; }
error() { log_error "$@"; }
debug() { log_debug "$@"; }

main() {
    log "=========================================="
    log "Creating RDS Snapshot - $ENVIRONMENT"
    log "=========================================="

    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"

    local db_identifier="${TF_RDS_INSTANCE_IDENTIFIER:-}"
    if [[ -z "$db_identifier" ]]; then
        # Try to get from endpoint
        local endpoint="${TF_RDS_ENDPOINT:-}"
        if [[ -n "$endpoint" && "$endpoint" != "None" ]]; then
            db_identifier=$(echo "$endpoint" | cut -d'.' -f1)
        fi
    fi

    if [[ -z "$db_identifier" || "$db_identifier" == "None" ]]; then
        error "RDS instance identifier not found in Terraform outputs"
        exit 1
    fi

    local snapshot_id="${db_identifier}-${SNAPSHOT_SUFFIX}"
    log "DB Instance: $db_identifier"
    log "Snapshot ID: $snapshot_id"

    # Create snapshot
    log "Creating snapshot..."
    aws rds create-db-snapshot \
        --db-instance-identifier "$db_identifier" \
        --db-snapshot-identifier "$snapshot_id" \
        --region "$AWS_REGION" \
        --output json

    log "Snapshot creation initiated. Waiting for completion..."

    # Wait for snapshot to be available
    aws rds wait db-snapshot-available \
        --db-snapshot-identifier "$snapshot_id" \
        --region "$AWS_REGION"

    log "✅ Snapshot created successfully: $snapshot_id"

    # Get snapshot details
    local snapshot_info
    snapshot_info=$(aws rds describe-db-snapshots \
        --db-snapshot-identifier "$snapshot_id" \
        --region "$AWS_REGION" \
        --output json)

    local size=$(echo "$snapshot_info" | jq -r '.DBSnapshots[0].AllocatedStorage')
    local status=$(echo "$snapshot_info" | jq -r '.DBSnapshots[0].Status')
    local created=$(echo "$snapshot_info" | jq -r '.DBSnapshots[0].SnapshotCreateTime')

    log "Snapshot Details:"
    log "  ID: $snapshot_id"
    log "  Size: ${size} GB"
    log "  Status: $status"
    log "  Created: $created"
}

main "$@"