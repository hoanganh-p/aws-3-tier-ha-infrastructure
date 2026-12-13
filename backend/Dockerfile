# syntax=docker/dockerfile:1

FROM golang:1.24.1-alpine3.21 AS base

ENV CGO_ENABLED=0 \
    GOFLAGS=-buildvcs=false

WORKDIR /app

COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod \
    go mod download

# dev stage
FROM base AS dev

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    go install github.com/air-verse/air@v1.61.0

COPY .air.toml ./

EXPOSE 8080

CMD ["air", "-c", ".air.toml"]

# builder stage
FROM base AS builder

COPY . .
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=linux \
    go build -trimpath -ldflags="-s -w" -o /out/server .

# prod stage
FROM alpine:3.21 AS prod

RUN apk add --no-cache ca-certificates tzdata \
    && addgroup -S -g 10001 appgroup \
    && adduser -S -u 10001 -G appgroup appuser

WORKDIR /app

COPY --from=builder /out/server .

USER 10001:10001

EXPOSE 8080

CMD ["./server"]