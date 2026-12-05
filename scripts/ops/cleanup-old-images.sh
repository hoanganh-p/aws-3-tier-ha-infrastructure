#!/bin/bash
# cleanup-old-images.sh - Clean up old ECR images
# Usage: ./cleanup-old-images.sh [environment] [--keep N] [--dry-run]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"

ENVIRONMENT="${1:-production}"
KEEP_COUNT=10
DRY_RUN=false

shift || true
for arg in "$@"; do
    case $arg in
        --keep)
            KEEP_COUNT="${2:-10}"
            shift
            ;;
        --dry-run) DRY_RUN=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [options]

Arguments:
  environment    Environment (production, development) [default: production]

Options:
  --keep N       Number of recent images to keep per repository [default: 10]
  --dry-run      Show what would be deleted without deleting
  --help, -h     Show this help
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
    log "=========================================="
    log "ECR Image Cleanup - $ENVIRONMENT"
    log "Keep: $KEEP_COUNT most recent per repo"
    log "Dry Run: $DRY_RUN"
    log "=========================================="

    parse_tf_outputs "$TERRAFORM_DIR" "TF_"
    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"
    if [[ -z "${ECR_PUBLIC_REGISTRY_ID:-}" ]]; then
        error "ECR_PUBLIC_REGISTRY_ID is required to manage ECR Public images"
        return 1
    fi

    local repos=("todo-app-backend" "todo-app-frontend")

    for repo in "${repos[@]}"; do
        log "Processing ECR Public repository: $repo"

        # Get all image tags sorted by push date (newest first)
        local image_details
        image_details=$(aws ecr-public describe-images \
            --repository-name "$repo" \
            --registry-id "$ECR_PUBLIC_REGISTRY_ID" \
            --region us-east-1 \
            --output json 2>/dev/null) || {
            warn "Repository not found or no images: $repo"
            continue
        }

        # Get image tags with push dates, exclude 'latest'
        local tags_json
        tags_json=$(echo "$image_details" | jq -r '
            .imageDetails[]
            | select(.imageTags != null)
            | .imageTags[] as $tag
            | select($tag != "latest")
            | {tag: $tag, pushedAt: .imagePushedAt}
        ' | jq -s 'sort_by(.pushedAt) | reverse')

        local total_tags=$(echo "$tags_json" | jq 'length')
        log "  Total tags (excl. latest): $total_tags"

        if [[ $total_tags -le $KEEP_COUNT ]]; then
            log "  No cleanup needed (${total_tags} <= ${KEEP_COUNT})"
            continue
        fi

        # Tags to delete (beyond KEEP_COUNT)
        local to_delete
        to_delete=$(echo "$tags_json" | jq -r ".[$KEEP_COUNT:] | .[].tag")

        local delete_count=0
        while IFS= read -r tag; do
            [[ -z "$tag" ]] && continue
            ((delete_count++))
            if [[ "$DRY_RUN" == "true" ]]; then
                log "  [DRY RUN] Would delete: $tag"
            else
                log "  Deleting: $tag"
                aws ecr-public batch-delete-image \
                    --repository-name "$repo" \
                    --registry-id "$ECR_PUBLIC_REGISTRY_ID" \
                    --image-ids imageTag="$tag" \
                    --region us-east-1 \
                    --output json >/dev/null
            fi
        done <<< "$to_delete"

        log "  Deleted: $delete_count image(s)"
    done

    log "=========================================="
    log "Cleanup completed"
    log "=========================================="
}

main "$@"