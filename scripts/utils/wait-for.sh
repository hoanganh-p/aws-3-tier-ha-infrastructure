#!/bin/bash
# wait-for.sh - Wait utilities for deployments
# Source this file: source "$(dirname "$0")/wait-for.sh"

set -euo pipefail

# Wait for HTTP endpoint to return expected status
wait_for_http() {
    local url="$1"
    local timeout="${2:-60}"
    local interval="${3:-5}"
    local expected_code="${4:-200}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    log_debug "Waiting for $url (timeout: ${timeout}s, expected: $expected_code)"

    while [[ $(date +%s) -lt $end_time ]]; do
        local http_code
        http_code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$url" 2>/dev/null || echo "000")

        if [[ "$http_code" == "$expected_code" ]]; then
            log_debug "$url returned $http_code ✓"
            return 0
        fi

        log_debug "$url returned $http_code, retrying in ${interval}s..."
        sleep "$interval"
    done

    log_error "$url did not return $expected_code within ${timeout}s"
    return 1
}

# Wait for TCP port
wait_for_tcp() {
    local host="$1"
    local port="$2"
    local timeout="${3:-30}"
    local interval="${4:-2}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    log_debug "Waiting for TCP $host:$port (timeout: ${timeout}s)"

    while [[ $(date +%s) -lt $end_time ]]; do
        if timeout 5 bash -c "</dev/tcp/$host/$port" 2>/dev/null; then
            log_debug "TCP $host:$port connected ✓"
            return 0
        fi

        sleep "$interval"
    done

    log_error "TCP $host:$port not available within ${timeout}s"
    return 1
}

# Wait for SSM command to complete
wait_for_ssm_command() {
    local command_id="$1"
    local timeout="${2:-300}"
    local region="${AWS_REGION:-us-east-1}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    log_debug "Waiting for SSM command $command_id (timeout: ${timeout}s)"

    while [[ $(date +%s) -lt $end_time ]]; do
        local status
        status=$(aws_retry aws ssm list-commands \
            --command-id "$command_id" \
            --region "$region" \
            --query "Commands[0].Status" \
            --output text 2>/dev/null || echo "Unknown")

        case "$status" in
            "Success")
                log_debug "SSM command $command_id completed successfully"
                return 0
                ;;
            "Failed"|"Cancelled"|"TimedOut"|"Cancelling")
                log_error "SSM command $command_id failed with status: $status"
                return 1
                ;;
            *)
                log_debug "SSM command status: $status, waiting..."
                sleep 5
                ;;
        esac
    done

    log_error "SSM command $command_id timed out after ${timeout}s"
    return 1
}

# Wait for RDS instance to be available
wait_for_rds_available() {
    local db_identifier="$1"
    local timeout="${2:-300}"
    local region="${AWS_REGION:-us-east-1}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    log_debug "Waiting for RDS $db_identifier to be available (timeout: ${timeout}s)"

    while [[ $(date +%s) -lt $end_time ]]; do
        local status
        status=$(aws_retry aws rds describe-db-instances \
            --db-instance-identifier "$db_identifier" \
            --region "$region" \
            --query 'DBInstances[0].DBInstanceStatus' \
            --output text 2>/dev/null || echo "Unknown")

        if [[ "$status" == "available" ]]; then
            log_debug "RDS $db_identifier is available"
            return 0
        fi

        log_debug "RDS status: $status, waiting..."
        sleep 10
    done

    log_error "RDS $db_identifier not available within ${timeout}s"
    return 1
}

# Wait for ASG instances to be InService
wait_for_asg_instances() {
    local asg_name="$1"
    local desired_count="${2:-1}"
    local timeout="${3:-300}"
    local region="${AWS_REGION:-us-east-1}"

    local start_time=$(date +%s)
    local end_time=$((start_time + timeout))

    log_debug "Waiting for ASG $asg_name to have $desired_count InService instances (timeout: ${timeout}s)"

    while [[ $(date +%s) -lt $end_time ]]; do
        local asg_info
        asg_info=$(aws_retry aws autoscaling describe-auto-scaling-groups \
            --auto-scaling-group-names "$asg_name" \
            --region "$region" \
            --output json 2>/dev/null)

        local in_service=$(echo "$asg_info" | jq -r '[.AutoScalingGroups[0].Instances[] | select(.LifecycleState=="InService")] | length')
        local healthy=$(echo "$asg_info" | jq -r '[.AutoScalingGroups[0].Instances[] | select(.HealthStatus=="Healthy")] | length')

        if [[ "$in_service" -ge "$desired_count" && "$healthy" -ge "$desired_count" ]]; then
            log_debug "ASG $asg_name has $in_service InService, $healthy Healthy instances"
            return 0
        fi

        log_debug "ASG: $in_service InService, $healthy Healthy (desired: $desired_count)"
        sleep 10
    done

    log_error "ASG $asg_name did not reach desired capacity within ${timeout}s"
    return 1
}

export -f wait_for_http wait_for_tcp wait_for_ssm_command wait_for_rds_available wait_for_asg_instances