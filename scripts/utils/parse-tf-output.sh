#!/bin/bash
# parse-tf-output.sh - Parse Terraform outputs to environment variables (modular architecture)
# Usage: source this file and call parse_tf_outputs

set -euo pipefail

# Source AWS helpers
source "$(dirname "${BASH_SOURCE[0]}")/aws-helpers.sh"

# Parse Terraform outputs and export as environment variables
parse_tf_outputs() {
    local tf_dir="${1:-$(dirname "$(dirname "$(dirname "${BASH_SOURCE[0]}")")")/terraform}"
    local prefix="${2:-TF_}"

    log_info "Parsing Terraform outputs from $tf_dir"

    if [[ ! -d "$tf_dir" ]]; then
        log_error "Terraform directory not found: $tf_dir"
        return 1
    fi

    cd "$tf_dir"

    # Get all outputs as JSON
    local outputs_json
    outputs_json=$(terraform output -json 2>/dev/null) || {
        log_error "Failed to get Terraform outputs. Run 'terraform apply' first."
        return 1
    }

    # Parse each output and export as environment variable
    echo "$outputs_json" | jq -r 'to_entries[] | "\(.key)=\(.value.value)"' | while IFS='=' read -r key value; do
        # Sanitize key name for environment variable
        local env_key="${prefix}$(echo "$key" | tr '[:lower:]' '[:upper:]' | tr '-' '_')"
        export "$env_key"="$value"
        log_debug "Exported $env_key=$value"
    done

    log_info "Terraform outputs parsed and exported with prefix: $prefix"
}

# Get specific Terraform output value
get_tf_output() {
    local output_name="$1"
    local tf_dir="${2:-$(dirname "$(dirname "$(dirname "${BASH_SOURCE[0]}")")")/terraform}"

    cd "$tf_dir"
    terraform output -raw "$output_name" 2>/dev/null
}

# Export all Terraform outputs as JSON to a file
export_tf_outputs_json() {
    local output_file="${1:-/tmp/tf-outputs.json}"
    local tf_dir="${2:-$(dirname "$(dirname "$(dirname "${BASH_SOURCE[0]}")")")/terraform}"

    cd "$tf_dir"
    terraform output -json > "$output_file"
    log_info "Terraform outputs exported to $output_file"
}

# New architecture helper: Get key outputs for ALB+ASG
get_alb_asg_config() {
    local tf_dir="${1:-$(dirname "$(dirname "$(dirname "${BASH_SOURCE[0]}")")")/terraform}"

    cd "$tf_dir"

    export TF_ASG_NAME=$(terraform output -raw asg_name 2>/dev/null || echo "")
    export TF_ALB_DNS_NAME=$(terraform output -raw alb_dns_name 2>/dev/null || echo "")
    export TF_ALB_ARN=$(terraform output -raw alb_arn 2>/dev/null || echo "")
    export TF_RDS_ENDPOINT=$(terraform output -raw rds_endpoint 2>/dev/null || echo "")
    export TF_RDS_INSTANCE_IDENTIFIER=$(terraform output -raw db_instance_identifier 2>/dev/null || echo "")
    export TF_CLOUDFRONT_DISTRIBUTION_URL=$(terraform output -raw cloudfront_distribution_url 2>/dev/null || echo "")
    export TF_CLOUDFRONT_DISTRIBUTION_ID=$(terraform output -raw cloudfront_distribution_id 2>/dev/null || echo "")
    export TF_FRONTEND_BUCKET_NAME=$(terraform output -raw frontend_bucket_name 2>/dev/null || echo "")
    export TF_ECR_REPOSITORY_ID=$(terraform output -raw ecr_repository_id 2>/dev/null || echo "")

    log_debug "ALB/ASG config loaded: ASG=$TF_ASG_NAME, ALB=$TF_ALB_DNS_NAME"
}

export -f parse_tf_outputs get_tf_output export_tf_outputs_json get_alb_asg_config