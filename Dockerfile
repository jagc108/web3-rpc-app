# syntax=docker/dockerfile:1
# Multi-arch friendly build (works on amd64 + arm64 hosts)
FROM --platform=$BUILDPLATFORM golang:1.22 AS build

ARG TARGETOS
ARG TARGETARCH

WORKDIR /src
COPY go.* ./
RUN go mod download

COPY . ./
# Ensure go.sum is populated (and avoids -mod=readonly issues in some environments)
RUN go mod tidy

RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH     go build -trimpath -ldflags="-s -w" -o /out/web3-rpc-app ./

FROM gcr.io/distroless/static-debian12:nonroot
WORKDIR /
COPY --from=build /out/web3-rpc-app /web3-rpc-app
USER nonroot:nonroot
ENTRYPOINT ["/web3-rpc-app"]
