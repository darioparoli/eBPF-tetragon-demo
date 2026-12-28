#!/usr/bin/env bash
# =============================================================================
# watch-events.sh  –  Human-readable Tetragon event viewer (demo helper)
#
# Run this in the SECOND terminal during the demo. It reads the raw JSON events
# exported by Tetragon and keeps only what matters for the story:
#   EXEC     a process started inside the 'demo' namespace   (observability)
#   BLOCKED  a TracingPolicy matched and SIGKILLed the caller (enforcement)
# Noise (kube-system, runc helper processes, process exits) is dropped.
#
# Usage:  ./scripts/watch-events.sh            live stream (Ctrl-C to stop)
#         ./scripts/watch-events.sh --replay   print past events and exit
#         add --hits to show only policy hits (BLOCKED lines)
# =============================================================================
set -uo pipefail

REPLAY=false; HITS=false
for a in "$@"; do
  case "$a" in
    --replay) REPLAY=true ;;
    --hits)   HITS=true ;;
    *) echo "unknown option: $a" >&2; exit 1 ;;
  esac
done

if $REPLAY; then LOG_ARGS=(--tail=20000); else LOG_ARGS=(-f --tail=0); fi

JQ_FILTER='
  def short: if length > 90 then .[0:90] + "…" else . end;
  def c(code; s): "\u001b[" + code + "m" + s + "\u001b[0m";
  if (.process_exec.process.pod.namespace == "demo") and ($hits | not) then
    .process_exec.process as $p
    | select($p.binary != "/proc/self/fd/6")
    | c("32"; "\(.time[11:19])  EXEC     ")
      + "\($p.pod.name)  \($p.binary) \(($p.arguments // "") | short)"
  elif .process_kprobe.process.pod.namespace == "demo" then
    .process_kprobe as $k
    | (if $k.action == "KPROBE_ACTION_SIGKILL" then c("1;31"; "BLOCKED  ") else c("1;33"; "ALERT    ") end) as $tag
    | "\(.time[11:19])  " + $tag
      + "\($k.process.pod.name)  \($k.process.binary)  "
      + "\($k.function_name | sub("__x64_sys_"; ""))(\(($k.args[0].string_arg // "") | short))\n"
      + "          ↳ " + c("36"; "\($k.policy_name)") + ": \($k.message // "")"
  else empty end
'

kubectl logs -n kube-system ds/tetragon -c export-stdout "${LOG_ARGS[@]}" 2>/dev/null \
  | jq -r --unbuffered --argjson hits "$HITS" "$JQ_FILTER"
