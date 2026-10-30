# Dockerfile
# Author: Kennt Kim
# Created: 2026-10-30 · Last updated: 2026-10-30
#
# Purpose: the push relay's image (Docs/design/08-PUSH.md §7.4): one static binary, built with
# CGO_ENABLED=0, in a scratch image with the system's certificate roots for api.push.apple.com, run
# as user 65532 with /data its own.
#
# Notes:
# - Built from the repository's root, which holds the engine the relay imports (its push wire):
#   docker build -f relay/Dockerfile --platform linux/amd64 -t spectashell-push .
#   Only what Dockerfile.dockerignore lets in is sent.

FROM golang:1.26 AS build
WORKDIR /src
COPY engine/go.mod engine/go.sum engine/
COPY engine/host/pushwire engine/host/pushwire
COPY relay relay
WORKDIR /src/relay
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /spectashell-push . && mkdir -p /data/backups

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /spectashell-push /spectashell-push
COPY --from=build --chown=65532:65532 /data /data
USER 65532:65532
EXPOSE 3300
HEALTHCHECK --interval=30s --timeout=6s --retries=3 CMD ["/spectashell-push", "healthcheck"]
ENTRYPOINT ["/spectashell-push"]
