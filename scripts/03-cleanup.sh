#!/usr/bin/env bash
# =============================================================================
# 03-cleanup.sh  –  Tear down everything after the demo
# =============================================================================
set -uo pipefail
RED='\033[0;31m'; GREEN='\033[0;32m'; CYAN='\033[0;36m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }

# The demo's Tetragon policies SIGKILL any process opening */.kube/config. The
# kind node shares the host kernel, so they also kill host-side kind/kubectl.
# Remove the node container with docker first (it doesn't read kubeconfig).
info "Removing kind node container(s)…"
docker rm -f tetragon-demo-control-plane >/dev/null 2>&1 || true
sleep 2

info "Deleting kind cluster 'tetragon-demo'…"
rm -f "${HOME}/.kube/config.lock"   # stale lock if a previous kind run was killed
kind delete cluster --name tetragon-demo && success "Cluster deleted."

# Files in the drop directory are written by root inside the node container.
info "Removing static pod drop directory…"
rm -rf /tmp/demo-manifests 2>/dev/null \
  || docker run --rm -v /tmp:/t busybox:latest rm -rf /t/demo-manifests
success "Cleaned up /tmp/demo-manifests."

success "All done."
