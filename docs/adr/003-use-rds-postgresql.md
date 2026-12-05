# ADR-003: Use RDS PostgreSQL

## Status

Accepted

## Context

The Todo application requires durable relational storage with backups and managed maintenance.

## Decision

Use Amazon RDS PostgreSQL instead of PostgreSQL on EC2.

## Consequences

- AWS manages patches, backups and supported database operations.
- Multi-AZ provides automatic database failover in production.
- Storage encryption and private networking are managed by the infrastructure.
- RDS is more expensive than self-managed PostgreSQL.
- Database endpoint and credentials still require secure configuration and monitoring.
