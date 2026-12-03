#!/usr/bin/env bash
# Watch a namespace from the CLI; when a workload breaks, ask HolmesGPT why and
# (optionally) let it fix it. Detection is plain kubectl (free, every few
# seconds); the LLM is called only when the set of problems changes, so a
# rate-limited model is not hammered.
#
#   ./scripts/holmes-watch.sh                      # sock-shop, diagnose + fix, gpt-4o
#   ./scripts/holmes-watch.sh -n sock-shop --diagnose-only
#   ./scripts/holmes-watch.sh -n sock-shop -m claude-haiku-5-5 -i 10
#
# Problems detected (each printed as a notification line):
#   - a Deployment/StatefulSet whose desired replicas dropped versus the
#     baseline taken at start (e.g. scaled to zero)
#   - ready replicas below desired (pods not starting, crash loops, quota)
#   - a Service with no ready endpoints (e.g. a selector matching no pods)
#   - Warning events seen since the watcher started (FailedCreate, BackOff, ...)
#
# Fixing uses the same guard rails as the ACE agent (agents/holmesgpt/run.sh):
# only these kubectl commands can change anything, everything else is refused.
# Notifications (optional): export NOTIFY_WEBHOOK_URL=<Slack/Mattermost incoming
# webhook or any endpoint accepting JSON POSTs> before starting. It posts when a
# problem is detected, when HolmesGPT has fixed it (with the commands it ran), and
# when the namespace is healthy again. The URL is read from the environment only
# (never a flag, so it stays out of `ps`) and is never printed. NOTIFY_FORMAT=json
# sends a structured event instead of Slack-style {"text": ...}.
# Needs: kubectl (current context), ~/.venvs/holmes (pip install holmesgpt),
# ACE's LiteLLM on localhost (LITELLM_PORT in .env) — see docs/open-source-sre-agents.md.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NS="sock-shop"; MODEL="gpt-4o"; INTERVAL=5; FIX=true
HOLMES_BIN="${HOLMES_BIN:-${HOME}/.venvs/holmes/bin/holmes}"
ALLOW="kubectl scale,kubectl rollout restart,kubectl patch,kubectl delete pod,kubectl set resources"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--namespace) NS="$2"; shift 2 ;;
    -m|--model) MODEL="$2"; shift 2 ;;
    -i|--interval) INTERVAL="$2"; shift 2 ;;
    --diagnose-only) FIX=false; shift ;;
    -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
done

cur() { grep -m1 "^$1=" "${REPO_ROOT}/.env" 2>/dev/null | cut -d= -f2- || true; }
[[ -x "${HOLMES_BIN}" ]] || { echo "HolmesGPT not found at ${HOLMES_BIN} (python3 -m venv ~/.venvs/holmes && ~/.venvs/holmes/bin/pip install holmesgpt)" >&2; exit 1; }
port="$(cur KIND_HOSTPORT_LITELLM)"; port="${port:-$(cur LITELLM_PORT)}"; port="${port:-14000}"
export OPENAI_API_BASE="http://localhost:${port}/v1"
export OPENAI_API_KEY="$(cur LITELLM_MASTER_KEY)"
export TOOL_MEMORY_LIMIT_MB="${TOOL_MEMORY_LIMIT_MB:-4096}"

ts() { date -u +%H:%M:%S; }

# notify <event> [namespace-text] : body from stdin. No-op unless NOTIFY_WEBHOOK_URL is set.
NOTIFY_BIN="${REPO_ROOT}/agents/holmesgpt/notify.py"
notify() {
  [[ -n "${NOTIFY_WEBHOOK_URL:-}" ]] || { cat > /dev/null; return 0; }
  python3 "${NOTIFY_BIN}" send --event "$1" --namespace "${NS}" --source holmes-watch || true
}
STATE_DIR="$(mktemp -d)"; trap 'rm -rf "${STATE_DIR}"' EXIT
CFG="${STATE_DIR}/holmes.yaml"
{
  echo "toolsets:"
  for t in kubernetes/core kubernetes/logs kubernetes/live-metrics core_investigation; do
    printf '  %s:\n    enabled: true\n' "$t"
  done
  if ${FIX}; then
    printf '  bash:\n    enabled: true\n    config:\n      builtin_allowlist: core\n      allow:\n'
    IFS=',' read -ra cmds <<< "${ALLOW}"; for c in "${cmds[@]}"; do printf '        - "%s"\n' "$c"; done
  fi
  for t in kubernetes/kube-prometheus-stack openshift/core openshift/logs openshift/live-metrics \
           openshift/security docker/core helm/core internet connectivity_check skills; do
    printf '  %s:\n    enabled: false\n' "$t"
  done
  ${FIX} || printf '  bash:\n    enabled: false\n'
} > "${CFG}"

# Baseline desired replicas per workload, taken when the watcher starts.
kubectl get deploy,statefulset -n "${NS}" -o jsonpath='{range .items[*]}{.kind}/{.metadata.name} {.spec.replicas}{"\n"}{end}' > "${STATE_DIR}/baseline" 2>/dev/null
start_iso="$(date -u +%FT%TZ)"
echo "[$(ts)] watching namespace ${NS} every ${INTERVAL}s (model ${MODEL}, $( ${FIX} && echo 'diagnose + fix' || echo 'diagnose only'))"
echo "[$(ts)] baseline: $(wc -l < "${STATE_DIR}/baseline") workloads. Notifications: $([[ -n "${NOTIFY_WEBHOOK_URL:-}" ]] && echo on || echo 'off (set NOTIFY_WEBHOOK_URL to enable)'). Ctrl+C to stop."

problems() {
  # Desired replicas below baseline, or ready below desired.
  kubectl get deploy,statefulset -n "${NS}" -o jsonpath='{range .items[*]}{.kind}/{.metadata.name} {.spec.replicas} {.status.readyReplicas}{"\n"}{end}' 2>/dev/null |
  while read -r name want ready; do
    ready="${ready:-0}"
    base="$(awk -v n="${name}" '$1==n{print $2}' "${STATE_DIR}/baseline")"
    if [[ -n "${base}" && "${want}" -lt "${base}" ]]; then echo "${name}: desired replicas dropped ${base} -> ${want}"
    elif [[ "${ready}" -lt "${want}" ]]; then echo "${name}: only ${ready}/${want} replicas ready"; fi
  done
  # Services whose selector matches no ready pod.
  for svc in $(kubectl get svc -n "${NS}" -o jsonpath='{range .items[?(@.spec.selector)]}{.metadata.name}{" "}{end}' 2>/dev/null); do
    n="$(kubectl get endpoints "${svc}" -n "${NS}" -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null | wc -w)"
    [[ "${n}" -eq 0 ]] && echo "service/${svc}: no ready endpoints"
  done
  # Warning events since the watcher started (reason + object, deduplicated).
  kubectl get events -n "${NS}" --field-selector type=Warning \
    -o jsonpath='{range .items[*]}{.lastTimestamp}{" "}{.reason}{" "}{.involvedObject.kind}/{.involvedObject.name}{"\n"}{end}' 2>/dev/null |
  awk -v s="${start_iso}" '$1>=s {print "event " $2 " on " $3}' | sort -u
}

last=""
while true; do
  now="$(problems | sort -u)"
  if [[ -n "${now}" && "${now}" != "${last}" ]]; then
    echo; echo "[$(ts)] PROBLEM detected in ${NS}:"; echo "${now}" | sed 's/^/    - /'
    { echo "Detected:"; echo "${now}" | sed 's/^/  - /'; } | notify issue
    if ${FIX}; then
      q="These problems were just detected in Kubernetes namespace ${NS}: $(echo "${now}" | paste -sd ';'). Find the root cause, fix it with the smallest safe kubectl change, then verify the fix. Report: root cause, the command you ran, verification result."
    else
      q="These problems were just detected in Kubernetes namespace ${NS}: $(echo "${now}" | paste -sd ';'). Find the root cause and explain why it happened. Do not change anything."
    fi
    echo "[$(ts)] asking HolmesGPT (${MODEL}) ..."
    "${HOLMES_BIN}" ask "${q}" --model="openai/${MODEL}" --config "${CFG}" \
      --no-interactive --no-echo --bash-always-deny --max-steps 15 < /dev/null 2>&1 |
      sed 's/\x1b\[[0-9;]*m//g' | grep -vE '^\s*$|Lazily|✅|^Using [0-9]+|Loaded models|Model: ' |
      grep -vE '^\s*Finished #|requested [0-9]+ tool|^\s*lines\) - /show|❌|Toolset|toolset|Refreshing|Config hash|Previously tracked|datasource|cost map|cost tracking|input/output_cost|entry to enable|Using selected model|--model, for all|toolsets_status|^\s*/tmp/|^\s*/bin/sh|^\s*(was not set|set|required\.|cilium: not found|vela: not found|run .az login.*)\s*$' |
      sed 's/^/    /' | tee "${STATE_DIR}/answer.txt"
    # What HolmesGPT actually ran to change something (its own tool-call lines), and its final report.
    ran="$(sed 's/^ *//' "${STATE_DIR}/answer.txt" | grep -E '^Running tool #[0-9]+ bash: kubectl (scale|rollout|patch|delete|set)' | sed -E 's/^Running tool #[0-9]+ bash: //' | sort -u)"
    report="$(sed 's/^    //' "${STATE_DIR}/answer.txt" | awk '/^AI:/{n=NR} {a[NR]=$0} END{if(n)for(i=n;i<=NR;i++)print a[i]}' | sed 's/^AI: *//' | head -c 1500)"
    if [[ -n "${ran}" ]]; then { echo "HolmesGPT ran:"; echo "${ran}" | sed 's/^/  - /'; echo; echo "${report}"; } | notify fix
    elif [[ -n "${report}" ]]; then echo "${report}" | notify issue; fi
    echo "[$(ts)] done. Re-checking ..."
    sleep "${INTERVAL}"
    after="$(problems | sort -u)"
    if [[ -z "${after}" ]]; then echo "[$(ts)] RESOLVED: namespace ${NS} has no problems now."; echo "No problems remain." | notify resolved
    else echo "[$(ts)] still open:"; echo "${after}" | sed 's/^/    - /'; fi
    last="${after}"
  elif [[ -z "${now}" && -n "${last}" ]]; then
    echo "[$(ts)] RESOLVED: namespace ${NS} has no problems now."; echo "No problems remain." | notify resolved; last=""
  fi
  sleep "${INTERVAL}"
done
