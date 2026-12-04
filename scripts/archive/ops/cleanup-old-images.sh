#!/bin/bash
# cleanup-old-images.sh - Clean up old ECR images to save costs
# Usage: ./cleanup-old-images.sh [--keep N] [--dry-run] [--verbose]
#
# Keeps the N most recent images per repository, deletes the rest.

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"

KEEP_COUNT=10
DRY_RUN=false
VERBOSE=false

for arg in "$@"; do
    case $arg in
        --keep) KEEP_COUNT="${2:-10}"; shift ;;
        --dry-run) DRY_RUN=true ;;
        --verbose|-v) VERBOSE=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [options]

Options:
  --keep N        Number of recent images to keep per repository [default: 10]
  --dry-run       Show what would be deleted without deleting
  --verbose, -v   Verbose output
  --help, -h      Show this help message

Environment Variables:
  AWS_REGION          AWS region [default: us-east-1]
  ECR_REPOSITORY      ECR repository ID (from Terraform if not set)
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

main() {
    log "=========================================="
    log "ECR Image Cleanup"
    log "Keep count: $KEEP_COUNT"
    log "Dry run: $DRY_RUN"
    log "=========================================="

    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-us-east-1}"
    export ECR_REPOSITORY="${ECR_REPOSITORY:-${TF_ECR_REPOSITORY_ID:-j1e7s5i4}}"
    export ECR_REGISTRY="${ECR_REGISTRY:-public.ecr.aws}"

    local repositories=(
        "${ECR_REPOSITORY}/todo-app-backend"
        "${ECR_REPOSITORY}/todo-app-frontend"
    )

    local total_deleted=0
    total_freed_mb=0

    for repo in "${repositories[@]}"; do
        log "Processing repository: $repo"

        # Get all image details
        local images_json=$(aws_retry ecr describe-images \
            --registry-id "$(echo "$repo" | cut -d'/' -f1)" \
            --repository-name "$(echo "$repo" | cut -d'/' -f2-)" \
            --query 'sort_by(imageDetails, &imagePushedAt)' \
            --output json)

        local image_count=$(echo "$images_json" | jq 'length')
        log "  Total images: $image_count"

        if [[ $image_count -le $KEEP_COUNT ]]; then
            log "  No cleanup needed (${image_count} <= ${KEEP_COUNT})"
            continue
        fi

        # Calculate images to delete (oldest first)
        local delete_count=$((image_count - KEEP_COUNT))
        local to_delete=$(echo "$images_json" | jq -r ".[:$delete_count] | .[] | .imageDigest")

        debug "  Images to delete: $delete_count"

        # Process each image to delete
        echo "$to_delete" | while IFS= read -r digest; do
            if [[ -z "$digest" || "$digest" == "null" ]]; then
                continue
            fi

            # Get image size and tags
            local img_info=$(echo "$images_json" | jq -r ".[] | select(.imageDigest==\"$digest\")")
            local size_bytes=$(echo "$img_info" | jq -r '.imageSizeInBytes // 0')
            local tags=$(echo "$img_info" | jq -r '.imageTags // [] | join(",")')
            local pushed=$(echo "$img_info" | jq -r '.imagePushedAt')

            local size_mb=$(echo "scale=2; $size_bytes/1024/1024" | bc)

            if [[ "$DRY_RUN" == "true" ]]; then
                log "  [DRY RUN] Would delete: $digest (tags: $tags, size: ${size_mb}MB, pushed: $pushed)"
            else
                log "  Deleting: $digest (tags: $tags, size: ${size_mb}MB)"
                aws_retry ecr batch-delete-image \
                    --registry-id "$(echo "$repo" | cut -d'/' -f1)" \
                    --repository-name "$(echo "$repo" | cut -d'/' -f2-)" \
                    --image-ids imageDigest="$digest" >/dev/null
            fi

            total_deleted=$((total_deleted + 1))
            total_freed_mb=$(echo "$total_freed_mb + $size_mb" | bc)
        done
    done

    if [[ "$DRY_RUN" == "true" ]]; then
        log "=========================================="
        log "Dry run complete - no images deleted"
        log "Would delete: $total_deleted images"
        log "Would free: ${total_freed_mb}MB"
        log "=========================================="
    else
        log "=========================================="
        log "Cleanup complete!"
        log "Deleted: $total_deleted images"
        log "Freed: ${total_freed_mb}MB"
        log "=========================================="

        send_notification "🧹 *ECR Cleanup Completed*\nDeleted: $total_deleted images\nFreed: ${total_freed_mb}MB\nKeep policy: Last $KEEP_COUNT per repo" "#36a64f"
    fi
}

main "$@"