# ADR-001: Use Terraform

## Status

Accepted

## Context

The infrastructure must be reproducible, reviewable and deployable across development and production environments.

## Decision

Use Terraform modular resources for AWS infrastructure.

## Consequences

- Infrastructure is declarative and version controlled.
- Reusable modules separate VPC, compute, database and delivery concerns.
- Terraform plans provide reviewable infrastructure changes.
- Remote state and locking are required for team operation.
- Provider upgrades require validation and version review.
