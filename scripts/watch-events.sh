#!/usr/bin/env bash
set -euo pipefail

replay=false hits=false color=false
[[ -t 1 && -z ${NO_COLOR:-} ]] && color=true
for arg in "$@"; do
  case "$arg" in
    --replay) replay=true ;;
    --hits) hits=true ;;
    -h|--help)
      echo "Usage: $0 [--hits] [--replay]"
      echo "Follow new events via gRPC. --hits hides EXEC. --replay reads retained exporter logs."
      exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

events() {
  local kube=(kubectl --context kind-tetragon-demo -n kube-system)
  if $replay; then
    "${kube[@]}" logs ds/tetragon -c export-stdout --tail=20000
  else
    local types=(-e PROCESS_KPROBE)
    if ! $hits; then types+=(-e PROCESS_EXEC); fi
    echo "Following new Tetragon events via gRPC (Ctrl-C to stop)" >&2
    "${kube[@]}" exec ds/tetragon -c tetragon -- tetra getevents -o json "${types[@]}"
  fi
}

events | jq -r --unbuffered --argjson hits "$hits" --argjson color "$color" '
  def short:
    tostring | gsub("[\u0000-\u001f\u007f-\u009f]"; " ")
    | if length > 90 then .[:90] + "…" else . end;
  def paint(code):
    if $color then "\u001b[" + code + "m" + . + "\u001b[0m" else . end;
  def action:
    (. // "UNKNOWN") | tostring | ltrimstr("KPROBE_ACTION_")
    | ({"0":"UNKNOWN","1":"POST","3":"SIGKILL","5":"OVERRIDE","10":"SIGNAL"}[.] // .)
    | short;
  def demo_policy:
    . == "detect-nsenter" or . == "detect-manifest-write" or . == "detect-sensitive-reads";

  ((.time // "")[11:19] | if . == "" then "--:--:--" else short end) as $time
  | if .process_kprobe then
      .process_kprobe as $k
      | $k.process.pod.namespace as $ns
      | select($ns == "demo" or ((($ns // "") == "") and ($k.policy_name | demo_policy)))
      | ($k.action | action) as $action
      | ($k.return_action | action) as $ret
      | ($k.args[0].string_arg // $k.args[0].file_arg.path // "?") as $target
      | "\($time)  \($action | paint(if . == "SIGKILL" or . == "SIGNAL" then "1;31" else "1;33" end))"
        + (if $ret == "UNKNOWN" then "" else "  return=\($ret)" end)
        + "  \($k.policy_name // "unknown" | short | paint("36"))"
        + "  ns=\(if ($ns // "") == "" then "unknown" else $ns end)"
        + "  pod=\($k.process.pod.name // "?" | short)  \($k.process.binary // "?" | short)"
        + "\n          ↳ \($k.function_name // "?" | short)(\($target | short))  \($k.message // "" | short)"
    elif ($hits | not) and .process_exec.process.pod.namespace == "demo" then
      .process_exec.process as $p
      | select($p.binary != "/proc/self/fd/6")
      | "\($time)  \("EXEC" | paint("32"))  \($p.pod.name | short)  \($p.binary | short) \($p.arguments // "" | short)"
    else empty end
'
