#!/usr/bin/env bash
# Build the claude-container image.
set -euo pipefail

IMAGE="${CLAUDE_CONTAINER_IMAGE:-claude-container:latest}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Container DNS must be routable (host resolvers are link-local, unreachable in netns).
CONTAINER_DNS="${CLAUDE_CONTAINER_DNS:-1.1.1.1 8.8.8.8}"
DNS_ARGS=()
for d in $CONTAINER_DNS; do DNS_ARGS+=(--dns="$d"); done

echo "Building $IMAGE from $HERE/Containerfile ..."
podman build "${DNS_ARGS[@]}" -t "$IMAGE" -f "$HERE/Containerfile" "$HERE"
echo "Done. Image: $IMAGE"
podman images "$IMAGE"
