# Testing

## Infrastructure validation

Run local validation before deployment:

```bash
make validate
make plan
```

The validation workflow includes:

- Terraform formatting.
- Terraform initialization.
- Terraform validation.
- Terraform plan.
- TFLint.
- Checkov.

## Backend testing

```bash
cd backend
go test ./...
go build ./...
```

Add tests for:

- Route registration.
- CRUD handlers.
- Invalid IDs and payloads.
- Database migration.
- Health endpoint behavior.

## Frontend testing

```bash
cd frontend
npm ci
npm test -- --watchAll=false
npm run build
```

Tests should cover:

- Rendering.
- Loading tasks.
- API success and failure states.
- Create, update and delete interactions.

## Integration testing

Run API and frontend tests with:

- A PostgreSQL test database.
- Docker Compose.
- Real health endpoints.
- HTTP status and JSON assertions.

Do not use production credentials or production data in test environments.

## Deployment testing

Before production:

1. Run integration tests locally with Docker Compose.
2. Verify backend health.
3. Verify task CRUD operations.
4. Verify CloudFront frontend behavior (after deploy).
5. Verify ASG replacement behavior.
6. Verify rollback to a previous image SHA.
7. Verify alarms and SNS delivery.

## Infrastructure security testing

Checkov and TFLint are used in CI. Before production, also verify:

- No public RDS endpoint.
- No public SSH rule.
- IMDSv2 is required.
- State bucket is private and encrypted.
- WAF rules are active.
- CloudFront allows HTTPS.
