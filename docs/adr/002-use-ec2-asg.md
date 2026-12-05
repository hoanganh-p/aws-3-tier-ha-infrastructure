# ADR-002: Use EC2 and Auto Scaling

## Status

Accepted

## Context

The project requires a containerized application tier with predictable infrastructure and low operational cost.

## Decision

Run Dockerized backend containers on EC2 instances managed by an Auto Scaling Group behind an Application Load Balancer.

## Consequences

- EC2 provides direct control over Docker hosts and instance configuration.
- ASG and ALB provide capacity scaling and instance-level high availability.
- Launch templates support repeatable ARM64 instance creation.
- The team must manage AMI and OS patching.
- ECS or Kubernetes can be considered if container orchestration needs increase.
