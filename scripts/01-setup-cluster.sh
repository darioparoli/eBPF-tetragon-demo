#!/usr/bin/env bash
# =============================================================================
# 01-setup-cluster.sh
# Creates a kind cluster and installs Tetragon via Helm.
# Run this ONCE before the demo.
# =============================================================================
set -euo pipefail

CLUSTER_NAME="tetragon-demo"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEMO_DIR="$(dirname "$SCRIPT_DIR")"

# ── colours ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
die()     { echo -e "${RED}[ERROR]${RESET} $*" >&2; exit 1; }

# ── prerequisites check ───────────────────────────────────────────────────────
info "Checking prerequisites…"
for cmd in docker kind kubectl helm; do
  if ! command -v "$cmd" &>/dev/null; then
    die "'$cmd' is not installed. See README.md for installation instructions."
  fi
done
success "All prerequisites found."

# ── verify Docker daemon is reachable ─────────────────────────────────────────
if ! docker info &>/dev/null; then
  die "Cannot connect to the Docker daemon.\n\
  Possible fixes:\n\
    1. Add yourself to the docker group and activate it:\n\
         sudo usermod -aG docker \$USER && newgrp docker\n\
    2. Or run this script with sudo.\n\
  Then re-run: ./scripts/01-setup-cluster.sh"
fi

# ── create host mount point for static pods ───────────────────────────────────
mkdir -p /tmp/demo-manifests
info "Static-pod drop dir: /tmp/demo-manifests"

# ── create kind cluster ───────────────────────────────────────────────────────
if kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$"; then
  warn "Cluster '${CLUSTER_NAME}' already exists – skipping creation."
else
  info "Creating kind cluster '${CLUSTER_NAME}'…"
  kind create cluster \
    --name "$CLUSTER_NAME" \
    --config "$DEMO_DIR/cluster/kind-config.yaml" \
    --wait 90s
  success "Cluster created."
fi

kubectl cluster-info --context "kind-${CLUSTER_NAME}"

# ── install Tetragon ──────────────────────────────────────────────────────────
info "Adding Cilium Helm repo…"
helm repo add cilium https://helm.cilium.io/ --force-update
helm repo update

info "Installing Tetragon (this may take ~2 minutes)…"
helm upgrade --install tetragon cilium/tetragon \
  --namespace kube-system \
  --set tetragon.enableProcessCred=true \
  --set tetragon.enableProcessNs=true \
  --wait --timeout 5m

success "Tetragon installed."

# ── build & load the vulnerable app image ─────────────────────────────────────
info "Building vulnerable-app Docker image…"
docker build -t vuln-app:demo "$DEMO_DIR/app"
info "Loading image into kind cluster…"
kind load docker-image vuln-app:demo --name "$CLUSTER_NAME"
success "Image loaded."

# ── deploy workloads ──────────────────────────────────────────────────────────
info "Deploying Kubernetes workloads…"
# Apply vuln-app first so the 'demo' namespace exists before attacker-pod.
# backdoor-static-pod.yaml is the attack payload – it must NOT be pre-deployed.
kubectl apply -f "$DEMO_DIR/manifests/vuln-app.yaml"
kubectl apply -f "$DEMO_DIR/manifests/attacker-pod.yaml"
kubectl rollout status deployment/vuln-app -n demo --timeout=90s
success "Workloads ready."

echo ""
echo -e "${BOLD}════════════════════════════════════════════════════════${RESET}"
echo -e "${GREEN}  Cluster is ready!  Run ./scripts/02-run-demo.sh to start.${RESET}"
echo -e "${BOLD}════════════════════════════════════════════════════════${RESET}"
