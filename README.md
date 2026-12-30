# Kubernetes Attack & Tetragon Detection – Live Demo

> **For educational purposes only.**  
> This demo reproduces a multi-stage Kubernetes attack on a fully local,
> isolated cluster so there is zero risk to any real system.

---

## What this demo shows

| Stage | Technique | MITRE ATT&CK for Containers |
|---|---|---|
| 1 | RCE via unpatched `/exec` endpoint | T1190 – Exploit Public-Facing Application |
| 2 | Simulated post-exploitation in a privileged pod (`CAP_SYS_ADMIN`) | T1611 – Escape to Host |
| 3 | Container escape via `nsenter` | T1611 – Escape to Host |
| 4 | Static pod injection (API-invisible backdoor) | T1053.007 – Scheduled Task: Container Orchestration Job |
| 5 | Sensitive file read (SA tokens, `/etc/shadow`) | T1552 – Unsecured Credentials |

**Defense**: Tetragon `TracingPolicy` objects hook `sys_execve` and `sys_openat`
in-kernel and issue a `SIGKILL` before the attack action can complete.

---

## Architecture

```
Your laptop (Linux VM)
└── Docker
    └── kind cluster  "tetragon-demo"
        ├── kube-system/  tetragon  (DaemonSet – eBPF agent)
        └── demo/
            ├── vuln-app   (Flask /exec endpoint – simulates RCE target)
            └── attacker   (privileged pod – simulates post-exploitation)
```

Traffic flow for the RCE step:
```
Your terminal  →  NodePort :30080  →  vuln-app pod  →  /exec?cmd=…
```

---

## Prerequisites

Install these tools on your Linux system (or WSL2 / Ubuntu VM on Windows):

| Tool | Install | Min version |
|---|---|---|
| Docker | `sudo apt install docker.io` or [docs.docker.com](https://docs.docker.com/engine/install/) | 20.10+ |
| kind | binary from [kind.sigs.k8s.io](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) or `go install sigs.k8s.io/kind@v0.33.0` | 0.20+ |
| kubectl | [kubernetes.io/docs/tasks/tools](https://kubernetes.io/docs/tasks/tools/) | 1.28+ |
| helm | `curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash` | 3.12+ |
| jq | `sudo apt install jq` | 1.6+ |

### Quick install (Debian / Ubuntu)

```bash
# Docker
sudo apt update && sudo apt install -y docker.io
sudo usermod -aG docker $USER   # logout + login after this

# kind (auto-detects AMD64 or ARM64)
[ $(uname -m) = x86_64 ] && curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.33.0/kind-linux-amd64
[ $(uname -m) = aarch64 ] && curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.33.0/kind-linux-arm64
chmod +x ./kind && sudo mv ./kind /usr/local/bin/kind

# kubectl (selects amd64 or arm64)
KUBECTL_ARCH=$(uname -m)
[ "$KUBECTL_ARCH" = x86_64 ] && KUBECTL_ARCH=amd64
[ "$KUBECTL_ARCH" = aarch64 ] && KUBECTL_ARCH=arm64
curl -LO "https://dl.k8s.io/release/$(curl -sL https://dl.k8s.io/release/stable.txt)/bin/linux/$KUBECTL_ARCH/kubectl"
chmod +x kubectl && sudo mv kubectl /usr/local/bin/kubectl

# helm
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# event watcher dependency
sudo apt install -y jq
```

---

## File Structure

```
eBPF-tetragon-demo/
├── cluster/
│   └── kind-config.yaml              # kind cluster definition
├── app/
│   ├── Dockerfile                    # builds the vulnerable app image
│   └── vuln_app.py                   # Flask RCE endpoint
├── manifests/
│   ├── vuln-app.yaml                 # vulnerable app Deployment + Service
│   ├── attacker-pod.yaml             # privileged attacker pod
│   └── backdoor-static-pod.yaml      # payload dropped in step 4
├── policies/
│   ├── policy-detect-nsenter.yaml         # blocks nsenter escape
│   ├── policy-detect-manifest-write.yaml  # blocks static pod injection
│   └── policy-detect-sensitive-reads.yaml # blocks sensitive file reads
├── attack/
│   └── attack.sh                     # step-by-step attack script
└── scripts/
    ├── 01-setup-cluster.sh           # one-time cluster bootstrap
    ├── 02-run-demo.sh                # live demo orchestrator
    ├── watch-events.sh               # live/replay Tetragon event viewer
    └── 03-cleanup.sh                 # tear down
```

---

## Running the Demo

### Step 1 – Bootstrap (do this before the presentation)

```bash
./scripts/01-setup-cluster.sh
```

This takes ~3–5 minutes (builds the Docker image, starts the cluster, installs Tetragon via Helm).

### Step 2 – Run the demo

**Option A: attack-first, then apply defense (recommended for a live talk)**

```bash
./scripts/02-run-demo.sh
```

The script pauses at each step so you can explain what is happening.
After the full attack chain runs, it applies the Tetragon policies and
re-runs the escape, persistence, and sensitive-file-read steps to show the
difference.

**Option B: defense already active (shows Tetragon blocking from the start)**

```bash
./scripts/02-run-demo.sh --with-defense
```

### Step 3 – Second terminal (Tetragon event stream)

Open a second terminal window and run:

```bash
./scripts/watch-events.sh
```

The watcher requires `jq`, follows new gRPC events, and displays the
simulated post-exploitation activity.
It shows events from `demo` and also accepts kprobes from
the three demo policies when the namespace is missing (`ns=unknown`).
It displays the [reported action](https://tetragon.io/docs/reference/grpc-api/)
such as `POST`, `SIGNAL` or `SIGKILL`, plus `return=` for a return action.
A `SIGNAL` label alone does not identify which signal was sent.

### Step 4 – Teardown

```bash
./scripts/03-cleanup.sh
```

---

## What Tetragon detects / blocks

| Policy file | Syscall hooked | Trigger | Action |
|---|---|---|---|
| `policy-detect-nsenter.yaml` | `sys_execve` | binary path ends with `/nsenter` | `SIGKILL` |
| `policy-detect-manifest-write.yaml` | `sys_openat` | path prefix `/etc/kubernetes/manifests` + write flag | `SIGKILL` |
| `policy-detect-sensitive-reads.yaml` | `sys_openat` | SA token paths or `/etc/shadow` | `SIGKILL` |

---

## Residual Risks

What Tetragon **does not** mitigate:

- The **initial RCE** – this is an application-layer bug. Tetragon sees the
  process (`/usr/bin/python3`) executing but cannot distinguish a legitimate
  request from a malicious one at that level.
- An attacker who **avoids monitored binaries** (e.g., writes to manifests via
  a custom Go binary with a different path, or via a bind-mounted socket).
- **eBPF evasion** – a sufficiently capable attacker with kernel access could
  attempt to disable or spoof the eBPF programs themselves.

These gaps map to residual risks that require complementary controls:
network policies, image signing (Sigstore/Cosign), admission webhooks, and
keeping the application code patched.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `docker: permission denied` | `sudo usermod -aG docker $USER` and re-login |
| kind cluster creation hangs | Ensure Docker daemon is running: `sudo systemctl start docker` |
| `helm: command not found` | Re-run the helm install curl command above |
| `tetra: command not found` / no output | Run `tetra` in the `tetragon` container (`-c tetragon`); the pod's default container is `export-stdout`, which has no `tetra`. If the pod is still starting: `kubectl rollout status ds/tetragon -n kube-system` |
| NodePort :30080 unreachable | Use the kind node IP: `kubectl get node -o wide` |
