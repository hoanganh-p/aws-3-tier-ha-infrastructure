#!/bin/bash
# health-check.sh - Comprehensive health check for ALB + ASG architecture
# Usage: ./health-check.sh [environment] [--verbose] [--json]

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"
readonly TERRAFORM_DIR="$PROJECT_ROOT/terraform"
readonly DEFAULT_REGION="us-east-1"

ENVIRONMENT="${1:-production}"
VERBOSE=false
OUTPUT_JSON=false

for arg in "$@"; do
    case $arg in
        --verbose|-v) VERBOSE=true ;;
        --json|-j) OUTPUT_JSON=true ;;
        --help|-h)
            cat <<EOF
Usage: $0 [environment] [options]

Arguments:
  environment    Environment to check (production, development) [default: production]

Options:
  --verbose, -v  Verbose output
  --json, -j     Output results as JSON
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
debug() { [[ "$VERBOSE" == "true" ]] && log_debug "$@"; }

# Results tracking
RESULTS=()
OVERALL_HEALTHY=true

add_result() {
    local component="$1"
    local status="$2"
    local message="$3"
    local details="${4:-}"

    RESULTS+=("$component|$status|$message|$details")

    if [[ "$status" != "healthy" ]]; then
        OVERALL_HEALTHY=false
    fi
}

check_alb_health() {
    log "Checking ALB health..."

    local alb_dns="${TF_ALB_DNS_NAME:-}"
    if [[ -z "$alb_dns" || "$alb_dns" == "None" ]]; then
        add_result "ALB" "unhealthy" "ALB DNS not found in Terraform outputs"
        return
    fi

    # Check health endpoint
    local response
    response=$(curl -s -w "\n%{http_code}" --max-time 10 "http://$alb_dns/health" 2>/dev/null) || {
        add_result "ALB" "unhealthy" "Failed to connect to ALB health endpoint" "DNS: $alb_dns"
        return
    }

    local http_code=$(echo "$response" | tail -1)
    local body=$(echo "$response" | head -n -1)

    if [[ "$http_code" == "200" ]]; then
        add_result "ALB" "healthy" "Health endpoint returned 200 OK" "DNS: $alb_dns"
    else
        add_result "ALB" "unhealthy" "Health endpoint returned HTTP $http_code" "DNS: $alb_dns, Body: $body"
    fi
}

check_api_health() {
    log "Checking API health..."

    local alb_dns="${TF_ALB_DNS_NAME:-}"
    if [[ -z "$alb_dns" || "$alb_dns" == "None" ]]; then
        add_result "API" "unhealthy" "ALB DNS not found"
        return
    fi

    local response
    response=$(curl -s -w "\n%{http_code}" --max-time 10 "http://$alb_dns/api/tasks" 2>/dev/null) || {
        add_result "API" "unhealthy" "Failed to connect to API endpoint"
        return
    }

    local http_code=$(echo "$response" | tail -1)
    local body=$(echo "$response" | head -n -1)

    if [[ "$http_code" == "200" ]]; then
        add_result "API" "healthy" "API endpoint returned 200 OK" "Response: $(echo "$body" | jq -c . 2>/dev/null || echo "$body")"
    else
        add_result "API" "unhealthy" "API endpoint returned HTTP $http_code" "Body: $body"
    fi
}

check_frontend_health() {
    log "Checking Frontend (CloudFront)..."

    local cf_url="${TF_CLOUDFRONT_DISTRIBUTION_URL:-}"
    if [[ -z "$cf_url" || "$cf_url" == "None" ]]; then
        add_result "Frontend" "unhealthy" "CloudFront URL not found in Terraform outputs"
        return
    fi

    local response
    response=$(curl -s -w "\n%{http_code}" --max-time 15 "$cf_url" 2>/dev/null) || {
        add_result "Frontend" "unhealthy" "Failed to connect to CloudFront" "URL: $cf_url"
        return
    }

    local http_code=$(echo "$response" | tail -1)

    if [[ "$http_code" == "200" ]]; then
        add_result "Frontend" "healthy" "Frontend accessible via CloudFront" "URL: $cf_url"
    else
        add_result "Frontend" "unhealthy" "CloudFront returned HTTP $http_code" "URL: $cf_url"
    fi
}

check_asg_health() {
    log "Checking ASG instance health..."

    local asg_name="${TF_ASG_NAME:-}"
    if [[ -z "$asg_name" || "$asg_name" == "None" ]]; then
        add_result "ASG" "unhealthy" "ASG name not found in Terraform outputs"
        return
    fi

    local asg_info
    asg_info=$(aws autoscaling describe-auto-scaling-groups \
        --auto-scaling-group-names "$asg_name" \
        --region "${AWS_REGION:-$DEFAULT_REGION}" \
        --output json 2>/dev/null) || {
        add_result "ASG" "unhealthy" "Failed to describe ASG" "ASG: $asg_name"
        return
    }

    local desired=$(echo "$asg_info" | jq -r '.AutoScalingGroups[0].DesiredCapacity')
    local in_service=$(echo "$asg_info" | jq -r '[.AutoScalingGroups[0].Instances[] | select(.LifecycleState=="InService")] | length')
    local healthy=$(echo "$asg_info" | jq -r '[.AutoScalingGroups[0].Instances[] | select(.HealthStatus=="Healthy")] | length')

    if [[ "$in_service" -eq "$desired" && "$healthy" -eq "$desired" ]]; then
        add_result "ASG" "healthy" "All $desired instances InService and Healthy" "Desired: $desired, InService: $in_service, Healthy: $healthy"
    else
        add_result "ASG" "degraded" "ASG capacity mismatch" "Desired: $desired, InService: $in_service, Healthy: $healthy"
    fi
}

check_rds_health() {
    log "Checking RDS health..."

    local rds_endpoint="${TF_RDS_ENDPOINT:-}"
    if [[ -z "$rds_endpoint" || "$rds_endpoint" == "None" ]]; then
        add_result "RDS" "unknown" "RDS endpoint not found in Terraform outputs"
        return
    fi

    # Check via CloudWatch metrics (no direct DB connection)
    local db_identifier="${TF_RDS_INSTANCE_IDENTIFIER:-}"
    if [[ -z "$db_identifier" ]]; then
        db_identifier=$(echo "$rds_endpoint" | cut -d'.' -f1)
    fi

    local cpu_util
    cpu_util=$(aws cloudwatch get-metric-statistics \
        --namespace AWS/RDS \
        --metric-name CPUUtilization \
        --dimensions Name=DBInstanceIdentifier,Value="$db_identifier" \
        --statistics Average \
        --period 300 \
        --start-time "$(date -u -d '5 minutes ago' +%Y-%m-%dT%H:%M:%S)" \
        --end-time "$(date -u +%Y-%m-%dT%H:%M:%S)" \
        --region "${AWS_REGION:-$DEFAULT_REGION}" \
        --output json 2>/dev/null | jq -r '.Datapoints[0].Average // "0"')

    # Check if DB is accessible (via RDS API)
    local db_status
    db_status=$(aws rds describe-db-instances \
        --db-instance-identifier "$db_identifier" \
        --region "${AWS_REGION:-$DEFAULT_REGION}" \
        --query 'DBInstances[0].DBInstanceStatus' \
        --output text 2>/dev/null || echo "unknown")

    if [[ "$db_status" == "available" ]]; then
        add_result "RDS" "healthy" "RDS instance available, CPU: ${cpu_util}%" "Endpoint: $rds_endpoint, Status: $db_status"
    else
        add_result "RDS" "unhealthy" "RDS instance status: $db_status" "Endpoint: $rds_endpoint"
    fi
}

check_ssm_agents() {
    log "Checking SSM agents..."

    local asg_name="${TF_ASG_NAME:-}"
    if [[ -z "$asg_name" || "$asg_name" == "None" ]]; then
        add_result "SSM" "unknown" "ASG name not found"
        return
    fi

    local instance_ids
    instance_ids=$(aws autoscaling describe-auto-scaling-groups \
        --auto-scaling-group-names "$asg_name" \
        --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId" \
        --output json \
        --region "${AWS_REGION:-$DEFAULT_REGION}" 2>/dev/null)

    local ids=($(echo "$instance_ids" | jq -r '.[]'))
    local online=0

    for id in "${ids[@]}"; do
        local ping_status
        ping_status=$(aws ssm describe-instance-information \
            --filters "Key=InstanceIds,Values=$id" \
            --query "InstanceInformationList[0].PingStatus" \
            --output text \
            --region "${AWS_REGION:-$DEFAULT_REGION}" 2>/dev/null || echo "NotFound")

        if [[ "$ping_status" == "Online" ]]; then
            ((online++))
        fi
    done

    if [[ $online -eq ${#ids[@]} && ${#ids[@]} -gt 0 ]]; then
        add_result "SSM" "healthy" "All ${#ids[@]} instances have SSM agent online"
    elif [[ $online -gt 0 ]]; then
        add_result "SSM" "degraded" "$online/${#ids[@]} instances have SSM agent online"
    else
        add_result "SSM" "unhealthy" "No instances have SSM agent online"
    fi
}

print_results() {
    if [[ "$OUTPUT_JSON" == "true" ]]; then
        # JSON output
        local json_results="["
        for result in "${RESULTS[@]}"; do
            IFS='|' read -r component status message details <<< "$result"
            json_results+="{\"component\":\"$component\",\"status\":\"$status\",\"message\":\"$message\",\"details\":\"$details\"},"
        done
        json_results="${json_results%,}]"
        echo "{\"overall\":\"$([ "$OVERALL_HEALTHY" == "true" ] && echo "healthy" || echo "unhealthy")\",\"checks\":$json_results}"
    else
        # Human-readable output
        echo
        echo "=========================================="
        echo "Health Check Results - $ENVIRONMENT"
        echo "=========================================="
        for result in "${RESULTS[@]}"; do
            IFS='|' read -r component status message details <<< "$result"
            local icon
            case $status in
                healthy) icon="✅" ;;
                degraded) icon="⚠️" ;;
                unhealthy) icon="❌" ;;
                unknown) icon="❓" ;;
                *) icon="❓" ;;
            esac
            echo "$icon $component: $message"
            [[ -n "$details" && "$VERBOSE" == "true" ]] && echo "   Details: $details"
        done
        echo "=========================================="
        if [[ "$OVERALL_HEALTHY" == "true" ]]; then
            echo "Overall: ✅ HEALTHY"
        else
            echo "Overall: ❌ UNHEALTHY"
        fi
    fi
}

main() {
    log "Loading Terraform outputs..."
    parse_tf_outputs "$TERRAFORM_DIR" "TF_"

    export AWS_REGION="${AWS_REGION:-$DEFAULT_REGION}"

    check_alb_health
    check_api_health
    check_frontend_health
    check_asg_health
    check_rds_health
    check_ssm_agents

    print_results

    [[ "$OVERALL_HEALTHY" == "true" ]] && exit 0 || exit 1
}

main "$@"