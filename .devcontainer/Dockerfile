FROM mcr.microsoft.com/devcontainers/go:1-1.22-bookworm

RUN apt-get update && apt-get install -y --no-install-recommends     curl jq make ca-certificates   && rm -rf /var/lib/apt/lists/*

# Nice-to-have: golangci-lint for consistent linting
ARG GOLANGCI_LINT_VERSION=v1.60.3
RUN curl -sSfL https://raw.githubusercontent.com/golangci/golangci-lint/master/install.sh   | sh -s -- -b /usr/local/bin ${GOLANGCI_LINT_VERSION}
