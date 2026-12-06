#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# KAgent 1.0.0 + Agent Substrate Local Demo Stack Setup
# ==============================================================================
# Idempotent setup script that:
#   1. Verifies prerequisites (docker, k3d/kind, kubectl, helm, env vars)
#   2. Creates a local Kubernetes v1.37+ cluster (k3d default, kind fallback)
#   3. Verifies certificates.k8s.io/v1 (PodCertificateRequest & ClusterTrustBundle)
#   4. Installs kagent CLI v1.0.0 and deploys KAgent + Agent Substrate (ate-system)
#   5. Waits for kagent-controller and workerpool/kagent-default to be Ready
#   6. Applies manifests/ and injects GOOGLE_API_KEY + GITHUB_TOKEN into Secrets
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CLUSTER_NAME="${CLUSTER_NAME:-kagent-demo}"
CLUSTER_PROVIDER="${CLUSTER_PROVIDER:-auto}" # auto | k3d | kind
KAGENT_VERSION="${KAGENT_VERSION:-v1.0.0}"
KAGENT_NAMESPACE="${KAGENT_NAMESPACE:-kagent}"
K3S_IMAGE="rancher/k3s:v1.37.0-k3s1"

log()  { printf "\033[1;34m[setup]\033[0m %s\n" "$*"; }
ok()   { printf "\033[1;32m[ok]\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[warn]\033[0m %s\n" "$*"; }
err()  { printf "\033[1;31m[error]\033[0m %s\n" "$*" >&2; exit 1; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || err "Required command not found: $1"
}

# ------------------------------------------------------------------------------
# 1. Check prerequisites
# ------------------------------------------------------------------------------
log "Checking prerequisites..."
require_cmd docker
require_cmd kubectl
require_cmd helm
require_cmd curl

if ! docker info >/dev/null 2>&1; then
  err "Docker daemon is not running or not reachable. Start Docker and retry."
fi

if [[ -z "${GOOGLE_API_KEY:-}" ]]; then
  err "GOOGLE_API_KEY is not set. Export your Google AI Studio API key and retry."
fi

if [[ -z "${GITHUB_TOKEN:-}" ]]; then
  err "GITHUB_TOKEN is not set. Export a GitHub Personal Access Token (PAT) and retry."
fi

# Resolve cluster provider (prefer k3d with v1.37 image, fall back to kind)
if [[ "${CLUSTER_PROVIDER}" == "auto" ]]; then
  if command -v k3d >/dev/null 2>&1; then
    log "Checking availability of ${K3S_IMAGE}..."
    if docker manifest inspect "${K3S_IMAGE}" >/dev/null 2>&1; then
      CLUSTER_PROVIDER="k3d"
    elif command -v kind >/dev/null 2>&1; then
      warn "${K3S_IMAGE} manifest not reachable; falling back to kind (kindest/node:v1.37.0)."
      CLUSTER_PROVIDER="kind"
    else
      err "Neither ${K3S_IMAGE} nor 'kind' is available."
    fi
  elif command -v kind >/dev/null 2>&1; then
    CLUSTER_PROVIDER="kind"
  else
    err "Neither 'k3d' nor 'kind' is installed. Install one and retry."
  fi
fi

ok "Prerequisites satisfied (provider: ${CLUSTER_PROVIDER})."

# ------------------------------------------------------------------------------
# 2. Create local Kubernetes v1.37+ cluster (idempotent)
# ------------------------------------------------------------------------------
if [[ "${CLUSTER_PROVIDER}" == "k3d" ]]; then
  require_cmd k3d
  if k3d cluster list -o json | grep -q "\"name\":\"${CLUSTER_NAME}\""; then
    log "k3d cluster '${CLUSTER_NAME}' already exists; switching kubeconfig context..."
    k3d kubeconfig merge "${CLUSTER_NAME}" --kubeconfig-switch-context >/dev/null
  else
    log "Creating k3d cluster '${CLUSTER_NAME}' from cluster/k3d-config.yaml..."
    k3d cluster create --config "${REPO_ROOT}/cluster/k3d-config.yaml"
  fi
elif [[ "${CLUSTER_PROVIDER}" == "kind" ]]; then
  require_cmd kind
  if kind get clusters | grep -qx "${CLUSTER_NAME}"; then
    log "kind cluster '${CLUSTER_NAME}' already exists; switching kubeconfig context..."
    kubectl config use-context "kind-${CLUSTER_NAME}" >/dev/null
  else
    log "Creating kind cluster '${CLUSTER_NAME}' from cluster/kind-config.yaml..."
    kind create cluster --config "${REPO_ROOT}/cluster/kind-config.yaml"
  fi
else
  err "Unsupported CLUSTER_PROVIDER='${CLUSTER_PROVIDER}'. Use 'auto', 'k3d', or 'kind'."
fi

ok "Cluster '${CLUSTER_NAME}' is active ($(kubectl config current-context))."

# ------------------------------------------------------------------------------
# 3. Verify Kubernetes >= 1.37 certificates.k8s.io/v1 APIs
# ------------------------------------------------------------------------------
log "Verifying certificates.k8s.io/v1 APIs (PodCertificateRequest & ClusterTrustBundle)..."
CERT_APIS="$(kubectl api-resources --api-group=certificates.k8s.io -o name)"

echo "${CERT_APIS}" | grep -q "podcertificaterequests.certificates.k8s.io" \
  || err "podcertificaterequests (certificates.k8s.io/v1) not found. Kubernetes >= 1.37 is required."
echo "${CERT_APIS}" | grep -q "clustertrustbundles.certificates.k8s.io" \
  || err "clustertrustbundles (certificates.k8s.io/v1) not found. Kubernetes >= 1.37 is required."

ok "Verified PodCertificateRequest and ClusterTrustBundle APIs."

# ------------------------------------------------------------------------------
# 4. Install kagent CLI v1.0.0 and deploy KAgent + Agent Substrate
# ------------------------------------------------------------------------------
export PATH="${HOME}/.local/bin:${PATH}"

if ! command -v kagent >/dev/null 2>&1; then
  log "Installing kagent CLI (${KAGENT_VERSION})..."
  curl -sL https://kagent.dev/install | bash -s -- --version "${KAGENT_VERSION}"
else
  log "kagent CLI already installed: $(kagent version 2>/dev/null || true)"
fi

require_cmd kagent

if kubectl get deployment kagent-controller -n "${KAGENT_NAMESPACE}" >/dev/null 2>&1; then
  log "KAgent control plane already installed in namespace '${KAGENT_NAMESPACE}'; skipping kagent install."
else
  log "Installing KAgent ${KAGENT_VERSION} + Agent Substrate (provider: Gemini)..."
  kagent install --provider Gemini
fi

# ------------------------------------------------------------------------------
# 5. Wait for kagent-controller and workerpool/kagent-default to be Ready
# ------------------------------------------------------------------------------
log "Waiting for deployment/kagent-controller in namespace '${KAGENT_NAMESPACE}'..."
kubectl rollout status deployment/kagent-controller -n "${KAGENT_NAMESPACE}" --timeout=300s

log "Waiting for Agent Substrate WorkerPool 'kagent-default' to be Ready..."
WP_NS="${KAGENT_NAMESPACE}"
if ! kubectl get workerpool kagent-default -n "${WP_NS}" >/dev/null 2>&1; then
  if kubectl get workerpool kagent-default -n ate-system >/dev/null 2>&1; then
    WP_NS="ate-system"
  fi
fi

# Poll until workerpool exists, then wait for Ready condition
for _ in $(seq 1 60); do
  if kubectl get workerpool kagent-default -n "${WP_NS}" >/dev/null 2>&1; then
    break
  fi
  sleep 5
done

kubectl wait --for=condition=Ready workerpool/kagent-default -n "${WP_NS}" --timeout=300s
ok "kagent-controller and workerpool/kagent-default (ns: ${WP_NS}) are Ready."

# ------------------------------------------------------------------------------
# 6. Apply manifests and inject runtime Secrets from environment
# ------------------------------------------------------------------------------
log "Ensuring namespace '${KAGENT_NAMESPACE}' exists..."
kubectl get namespace "${KAGENT_NAMESPACE}" >/dev/null 2>&1 || kubectl create namespace "${KAGENT_NAMESPACE}"

log "Applying KAgent 1.0.0 manifests..."
kubectl apply -f "${REPO_ROOT}/manifests/01-model-and-egress.yaml"

# Upsert real Secrets from shell environment so tokens are never stored in Git
log "Syncing kagent-gemini and github-mcp-token Secrets from environment..."
kubectl create secret generic kagent-gemini \
  -n "${KAGENT_NAMESPACE}" \
  --from-literal="GOOGLE_API_KEY=${GOOGLE_API_KEY}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic github-mcp-token \
  -n "${KAGENT_NAMESPACE}" \
  --from-literal="token=${GITHUB_TOKEN}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f "${REPO_ROOT}/manifests/02-github-mcp.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/03-agent.yaml"

log "Waiting for Agent 'github-triage-agent' to report Ready=True..."
kubectl wait --for=condition=Ready agent/github-triage-agent -n "${KAGENT_NAMESPACE}" --timeout=180s

ok "KAgent 1.0.0 + Agent Substrate demo stack is Ready!"
echo ""
kubectl get agents,agenttemplates,harnesses,modelconfigs,remotemcpservers,egresspolicies -n "${KAGENT_NAMESPACE}"
echo ""
kubectl get actortemplates,workerpools -A
echo ""
log "Next: Follow DEMO_RUNBOOK.md to port-forward the KAgent UI and run the walkthrough."
