#!/usr/bin/env bash
# =============================================================================
# 02-run-demo.sh  –  Live Demo Orchestrator
#
# This is the main script you run DURING the presentation.
# It walks through each phase interactively, pausing for your commentary.
#
# Usage:  ./scripts/02-run-demo.sh [--with-defense]
#   --with-defense   Apply Tetragon policies BEFORE the attack so the
#                    audience sees the detection/blocking in action.
#   (default)        Run the attack first, THEN apply policies and re-run
#                    steps 3, 4 & 5 to show the difference.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEMO_DIR="$(dirname "$SCRIPT_DIR")"
WITH_DEFENSE=false
[[ "${1:-}" == "--with-defense" ]] && WITH_DEFENSE=true

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; BOLD='\033[1m'; RESET='\033[0m'

banner() {
  echo ""
  echo -e "${BOLD}${CYAN}╔══════════════════════════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}${CYAN}║  $1${RESET}"
  echo -e "${BOLD}${CYAN}╚══════════════════════════════════════════════════════════╝${RESET}"
  echo ""
}
info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
pause()   { echo -e "\n  ${YELLOW}[Press ENTER to continue…]${RESET}"; read -r; }
section() { echo -e "\n${BOLD}${MAGENTA}━━━ $1 ━━━${RESET}\n"; }

# ── verify cluster is up ──────────────────────────────────────────────────────
if ! kubectl cluster-info --context kind-tetragon-demo &>/dev/null; then
  echo -e "${RED}[ERROR]${RESET} Cluster not running. Run ./scripts/01-setup-cluster.sh first."
  exit 1
fi

# Get the node IP (kind binds NodePort to the Docker container IP)
NODE_IP=$(kubectl get nodes tetragon-demo-control-plane \
  -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null \
  || echo "127.0.0.1")

# ─────────────────────────────────────────────────────────────────────────────
banner "Kubernetes Security Observability with eBPF & Tetragon – Live Demo"
# ─────────────────────────────────────────────────────────────────────────────
info "Cluster : kind-tetragon-demo"
info "Node IP : $NODE_IP"
info "Defense : $WITH_DEFENSE"
echo ""

section "ENVIRONMENT OVERVIEW"
info "Running pods:"
kubectl get pods --all-namespaces -o wide 2>/dev/null | grep -v "^$"
echo ""
info "Tetragon DaemonSet:"
kubectl get pods -n kube-system -l app.kubernetes.io/name=tetragon 2>/dev/null
pause

# ─────────────────────────────────────────────────────────────────────────────
if $WITH_DEFENSE; then
  section "APPLYING TETRAGON TRACING POLICIES (defense-first mode)"
  info "Loading all three TracingPolicies…"
  kubectl apply -f "$DEMO_DIR/policies/"
  sleep 2
  info "Active policies:"
  kubectl get tracingpolicies 2>/dev/null || kubectl get tp 2>/dev/null || true
  pause
fi

# ─────────────────────────────────────────────────────────────────────────────
if $WITH_DEFENSE; then
  section "PHASE 1 – ATTACK (with Tetragon policies active)"
else
  section "PHASE 1 – ATTACK (without Tetragon policies active)"
fi
# ─────────────────────────────────────────────────────────────────────────────
info "Starting Tetragon event watcher in background (open a split terminal to watch it live)…"
info ""
info "  Run this in a second terminal:"
echo -e "    ${BOLD}./scripts/watch-events.sh${RESET}"
pause

bash "$DEMO_DIR/attack/attack.sh" "$NODE_IP"

# ─────────────────────────────────────────────────────────────────────────────
if ! $WITH_DEFENSE; then
  section "PHASE 2 – DEFENSE: Apply Tetragon TracingPolicies"
  # ─────────────────────────────────────────────────────────────────────────────
  banner "Now we apply Tetragon policies and repeat the escape, persistence + exfiltration steps"

  info "Applying TracingPolicies…"
  kubectl apply -f "$DEMO_DIR/policies/"
  sleep 3
  info "Policies loaded:"
  kubectl get tracingpolicies 2>/dev/null || kubectl get tp 2>/dev/null || true
  pause

  # ── Re-run step 3 (nsenter escape) with policy active ─────────────────────
  section "RE-RUN Step 3 – Container Escape (Tetragon policy active)"
  info "Attempting nsenter escape again… Tetragon should SIGKILL the process."
  echo ""
  echo -e "  ${RED}[ATTACK]${RESET} kubectl exec -n demo attacker -- nsenter --mount=/proc/1/ns/mnt -- id"
  ESCAPE_RESULT=$(kubectl exec -n demo attacker -- \
    nsenter --mount=/proc/1/ns/mnt -- id 2>&1 || true)
  echo -e "  ${GREEN}[OUTPUT]${RESET} $ESCAPE_RESULT"
  if echo "$ESCAPE_RESULT" | grep -qi "killed\|signal\|error\|exit code 137"; then
    echo -e "\n  ${GREEN}✔ Tetragon BLOCKED the escape – process killed before nsenter could run.${RESET}"
  else
    echo -e "\n  ${YELLOW}(Check the Tetragon event stream in the second terminal for the detection event.)${RESET}"
  fi
  pause

  # ── Re-run step 4 (manifest write) with policy active ─────────────────────
  section "RE-RUN Step 4 – Static Pod Injection (Tetragon policy active)"
  info "Attempting to write backdoor manifest… Tetragon should SIGKILL the process."
  echo ""
  echo -e "  ${RED}[ATTACK]${RESET} kubectl exec -n demo attacker -- tee /host/etc/kubernetes/manifests/backdoor2.yaml"
  MANIFEST_RESULT=$(kubectl exec -n demo attacker -- \
    sh -c 'echo "test" > /host/etc/kubernetes/manifests/backdoor2.yaml' 2>&1 || true)
  echo -e "  ${GREEN}[OUTPUT]${RESET} $MANIFEST_RESULT"
  if echo "$MANIFEST_RESULT" | grep -qi "killed\|signal\|error\|permission\|exit code 137"; then
    echo -e "\n  ${GREEN}✔ Tetragon BLOCKED the manifest write – static pod injection prevented.${RESET}"
  else
    echo -e "\n  ${YELLOW}(Check the Tetragon event stream for the process_kprobe event.)${RESET}"
  fi
  pause

  # ── Re-run step 5 (sensitive host-file read) with policy active ────────────
  section "RE-RUN Step 5 – Data Exfiltration (Tetragon policy active)"
  info "Attempting to read /host/etc/shadow… Tetragon should SIGKILL the reader."
  echo ""
  echo -e "  ${RED}[ATTACK]${RESET} kubectl exec -n demo attacker -- sh -c 'cat /host/etc/shadow >/dev/null'"
  READ_RESULT=$(kubectl exec -n demo attacker -- \
    sh -c 'cat /host/etc/shadow >/dev/null' 2>&1)
  READ_STATUS=$?
  echo -e "  ${GREEN}[OUTPUT]${RESET} exit status: $READ_STATUS${READ_RESULT:+; $READ_RESULT}"
  if [[ $READ_STATUS -eq 137 ]] || echo "$READ_RESULT" | grep -qi "killed\|signal 9"; then
    echo -e "\n  ${GREEN}✔ Sensitive-file reader was killed; check the Tetragon event stream for the policy hit.${RESET}"
  else
    echo -e "\n  ${YELLOW}(Check the Tetragon event stream for the detect-sensitive-reads event.)${RESET}"
  fi
  pause
fi

section "TETRAGON EVENT STREAM – Show logged events"
# ─────────────────────────────────────────────────────────────────────────────

info "Enforcement counters kept in-kernel (NENFORCE = processes killed by the policy):"
kubectl exec -n kube-system ds/tetragon -c tetragon -- tetra tracingpolicy list 2>/dev/null \
  | awk 'NR==1 {printf "  %-24s %-8s %s\n", "POLICY", "MODE", "KILLED"} NR>1 {printf "  %-24s %-8s %s\n", $2, $10, $12}' \
  || warn "Could not read policy counters."
pause

# ─────────────────────────────────────────────────────────────────────────────
banner "Demo Complete"
# ─────────────────────────────────────────────────────────────────────────────
echo -e "${BOLD}What we demonstrated:${RESET}"
echo "  1. RCE via an unpatched application endpoint (/exec)"
echo "  2. Privilege escalation using overly permissive Linux capabilities"
echo "  3. Container escape via nsenter into the host PID namespace"
echo "  4. API-invisible backdoor via static pod manifest injection"
echo "  5. Data exfiltration of sensitive host-level files"
echo ""
echo -e "${BOLD}What Tetragon detected / blocked:${RESET}"
echo "  ✔ nsenter call → process_exec event + SIGKILL (in-kernel, before escape)"
echo "  ✔ Write to /etc/kubernetes/manifests → process_kprobe event + SIGKILL"
echo "  ✔ Read of /host/etc/shadow → process_kprobe event + SIGKILL"
echo ""
echo -e "${BOLD}What Tetragon CANNOT mitigate (risk residual):${RESET}"
echo "  ✗ The initial RCE at the application layer (Tetragon sees the process"
echo "    but cannot fix an unpatched vulnerability)"
echo "  ✗ Attacks that do not invoke the monitored syscalls / binaries"
echo "  ✗ eBPF-aware attackers who detect Tetragon and use alternative paths"
echo ""
echo -e "${YELLOW}To tear down the cluster:  ./scripts/03-cleanup.sh${RESET}"
