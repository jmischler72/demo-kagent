#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Clean teardown of the local KAgent 1.0.0 + Agent Substrate demo cluster
# ==============================================================================

CLUSTER_NAME="${CLUSTER_NAME:-kagent-demo}"

log() { printf "\033[1;34m[teardown]\033[0m %s\n" "$*"; }
ok()  { printf "\033[1;32m[ok]\033[0m %s\n" "$*"; }

DELETED=false

if command -v k3d >/dev/null 2>&1; then
  if k3d cluster list -o json 2>/dev/null | grep -q "\"name\":\"${CLUSTER_NAME}\""; then
    log "Deleting k3d cluster '${CLUSTER_NAME}'..."
    k3d cluster delete "${CLUSTER_NAME}"
    DELETED=true
  fi
fi

if command -v kind >/dev/null 2>&1; then
  if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
    log "Deleting kind cluster '${CLUSTER_NAME}'..."
    kind delete cluster --name "${CLUSTER_NAME}"
    DELETED=true
  fi
fi

if [[ "${DELETED}" == "true" ]]; then
  ok "Cluster '${CLUSTER_NAME}' removed cleanly."
else
  log "No local k3d or kind cluster named '${CLUSTER_NAME}' was found."
fi
