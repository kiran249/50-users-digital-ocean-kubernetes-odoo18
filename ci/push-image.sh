#!/usr/bin/env bash
# Push the build's image to Harbor (REGISTRY).
# shellcheck source=ci/lib.sh
source "$(dirname "$0")/lib.sh"
require_env REGISTRY REGISTRY_USER REGISTRY_PASSWORD DOCKER_IMAGE BUILD_NUMBER

log "Logging in to ${REGISTRY}..."
printf '%s' "${REGISTRY_PASSWORD}" | docker login "${REGISTRY}" -u "${REGISTRY_USER}" --password-stdin >/dev/null \
    || die "Registry login failed."

docker push "$(image_tag)"
docker push "${DOCKER_IMAGE}:latest"
log "Docker image push completed: $(image_tag)"
