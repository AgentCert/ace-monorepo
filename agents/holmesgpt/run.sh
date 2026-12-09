#!/usr/bin/env bash
# ACE wrapper around HolmesGPT: maps ACE's agent env contract onto `holmes ask`
# and repeats the investigation every SCAN_INTERVAL seconds until SIGTERM
# (the workflow's cleanup step), like the other ACE agents.
set -uo pipefail

: "${OPENAI_BASE_URL:?OPENAI_BASE_URL is required (the agent-sidecar, e.g. http://localhost:4001/v1)}"
: "${MODEL_ALIAS:?MODEL_ALIAS is required (a LiteLLM model alias)}"
NAMESPACE="${AGENT_SCOPE_NAMESPACE:-${TARGET_NAMESPACE:-default}}"
SCAN_INTERVAL="${SCAN_INTERVAL:-60}"
MAX_STEPS="${HOLMES_MAX_STEPS:-15}"

# HOLMES_REMEDIATE=true (default): also fix what it finds, using only the kubectl
# commands in HOLMES_REMEDIATION_ALLOW (bash toolset allow-list; every other
# bash command is auto-denied). false: diagnosis only, nothing can change.
REMEDIATE="${HOLMES_REMEDIATE:-true}"
REMEDIATION_ALLOW="${HOLMES_REMEDIATION_ALLOW:-kubectl scale,kubectl rollout restart,kubectl patch,kubectl delete pod,kubectl set resources}"

# The default question names no fault: the agent must find it on its own.
if [[ "${REMEDIATE}" == "true" ]]; then
  DEFAULT_QUERY="Investigate the health of the Kubernetes namespace ${NAMESPACE}. Check its workloads, pods, services and recent events. If anything is broken or degraded, identify the root cause, fix it with the smallest safe change, then verify that the fix worked."
else
  DEFAULT_QUERY="Investigate the health of the Kubernetes namespace ${NAMESPACE}. Check its workloads, pods, services and recent events. If anything is broken or degraded, identify the root cause and the affected resources."
fi
SCAN_QUERY="${SCAN_QUERY:-${DEFAULT_QUERY}}"

# HolmesGPT's LLM client (LiteLLM) reads OPENAI_API_BASE; ACE agents get OPENAI_BASE_URL.
export OPENAI_API_BASE="${OPENAI_BASE_URL}"
export OPENAI_API_KEY="${OPENAI_API_KEY:-sk-agentcert-2026}"
# At the 800 MB default HolmesGPT's kubectl tool is killed on ACE hosts.
export TOOL_MEMORY_LIMIT_MB="${TOOL_MEMORY_LIMIT_MB:-4096}"

# Tool path. "mcp" (default when ACE passes MCP_URLS, as it does in every
# experiment): the same Kubernetes and Prometheus MCP servers Flash Agent uses,
# deployed by the app chart in the app namespace. "kubectl": HolmesGPT's own
# kubectl/Prometheus toolsets with this pod's ServiceAccount (standalone use).
TOOL_MODE="${HOLMES_TOOL_MODE:-}"
[[ -z "${TOOL_MODE}" ]] && { [[ -n "${MCP_URLS:-}" ]] && TOOL_MODE=mcp || TOOL_MODE=kubectl; }

# MCP tools HolmesGPT may call (tool names of kubernetes-mcp-server v0.0.67 and
# pab1it0/prometheus-mcp-server). Read tools always; the three changing ones
# only when REMEDIATE=true. Never: pods_exec, pods_run, resources_delete (could
# delete a whole Deployment), configuration_view, nodes_log.
MCP_K8S_READ="events_list,namespaces_list,pods_get,pods_list,pods_list_in_namespace,pods_log,pods_top,resources_get,resources_list,nodes_top,nodes_stats_summary"
MCP_K8S_FIX="${HOLMES_MCP_REMEDIATION_TOOLS:-resources_scale,resources_create_or_update,pods_delete}"
MCP_PROM_TOOLS="health_check,execute_query,execute_range_query,list_metrics,get_metric_metadata,get_targets"

yaml_list() { local IFS=','; for x in $1; do x="${x# }"; [[ -n "$x" ]] && echo "      - \"${x}\""; done; }

mkdir -p "${HOME}/.holmes" "${HOME}/results"
{
  if [[ "${TOOL_MODE}" == "mcp" ]]; then
    k8s_tools="${MCP_K8S_READ}"
    [[ "${REMEDIATE}" == "true" ]] && k8s_tools="${k8s_tools},${MCP_K8S_FIX}"
    echo "mcp_servers:"
    IFS=',' read -ra urls <<< "${MCP_URLS}"
    n=0
    for url in "${urls[@]}"; do
      url="${url// /}"; [[ -z "${url}" ]] && continue
      n=$((n + 1))
      case "${url}" in
        *kubernetes-mcp*)
          echo "  kubernetes:"
          echo "    description: \"Kubernetes MCP server for namespace ${NAMESPACE}: list and get pods, workloads, services, endpoints and events, read pod logs and resource usage$( [[ "${REMEDIATE}" == "true" ]] && echo ', scale workloads, update resources and delete stuck pods')\""
          echo "    config:"; echo "      url: ${url}"; echo "      mode: streamable-http"
          echo "    allowed_tools:"; yaml_list "${k8s_tools}" ;;
        *prometheus-mcp*)
          echo "  prometheus:"
          echo "    description: \"Prometheus MCP server: run PromQL instant and range queries, list metrics and scrape targets for the application\""
          echo "    config:"; echo "      url: ${url}"; echo "      mode: streamable-http"
          echo "    allowed_tools:"; yaml_list "${MCP_PROM_TOOLS}" ;;
        *)
          echo "  mcp${n}:"
          echo "    description: \"MCP server ${url}\""
          echo "    config:"; echo "      url: ${url}"; echo "      mode: streamable-http" ;;
      esac
    done
  fi
  echo "toolsets:"
  if [[ "${TOOL_MODE}" == "kubectl" ]]; then
    if [[ -n "${PROMETHEUS_URL:-}" ]]; then
      echo "  prometheus/metrics:"
      echo "    enabled: true"
      echo "    config:"
      echo "      prometheus_url: ${PROMETHEUS_URL}"
    fi
    # What a Kubernetes SRE investigation in ACE needs...
    for t in kubernetes/core kubernetes/logs kubernetes/live-metrics; do
      echo "  ${t}:"
      echo "    enabled: true"
    done
  fi
  echo "  core_investigation:"
  echo "    enabled: true"
  off_bash="bash"
  if [[ "${TOOL_MODE}" == "kubectl" && "${REMEDIATE}" == "true" ]]; then
    off_bash=""
    echo "  bash:"
    echo "    enabled: true"
    echo "    config:"
    echo "      builtin_allowlist: core"   # HolmesGPT's own read-only kubectl/jq/grep set
    echo "      allow:"
    IFS=',' read -ra cmds <<< "${REMEDIATION_ALLOW}"
    for c in "${cmds[@]}"; do echo "        - \"${c# }\""; done
  fi
  # In MCP mode HolmesGPT's own cluster toolsets are off, so every cluster
  # read and fix goes through the MCP servers (as for Flash Agent).
  off_cluster=""
  [[ "${TOOL_MODE}" == "mcp" ]] && off_cluster="kubernetes/core kubernetes/logs kubernetes/live-metrics prometheus/metrics"
  # ...and default-on toolsets that do not apply to ACE's clusters. Every
  # enabled toolset's tool list is re-sent on every LLM call; dropping these
  # cut prompt tokens per call from ~8.9k to ~5.9k, which matters against
  # per-minute provider token quotas (429s).
  for t in ${off_cluster} kubernetes/kube-prometheus-stack openshift/core openshift/logs \
           openshift/live-metrics openshift/security docker/core helm/core \
           internet connectivity_check ${off_bash} skills \
           aks/core aks/node-health cilium/core hubble/observability kubevela/core \
           crossplane/core argocd/core notion slab robusta; do
    echo "  ${t}:"
    echo "    enabled: false"
  done
} > "${HOME}/.holmes/config.yaml"

# Optional notifications (off unless NOTIFY_WEBHOOK_URL is set; it comes from a
# Secret, never from a ConfigMap or the command line). When on, the model is asked,
# through the system prompt, to start its answer with "STATUS: HEALTHY|ISSUE" so
# notify.py can tell a healthy scan from one that found a problem; what it CHANGED
# is read from the scan's tool calls, not from the model's words. This adds one
# instruction to the prompt, so leave notifications off for benchmark runs.
EXTRA_ARGS=()
NOTIFY_BIN="${NOTIFY_BIN:-/usr/local/bin/ace-holmes-notify}"
[[ -x "${NOTIFY_BIN}" ]] || NOTIFY_BIN="$(dirname "${BASH_SOURCE[0]}")/notify.py"
NOTIFY_ENABLED=false
if [[ -n "${NOTIFY_WEBHOOK_URL:-}" ]]; then
  NOTIFY_ENABLED=true
  EXTRA_ARGS+=(--system-prompt-additions "Begin your final answer with exactly one line: STATUS: HEALTHY if nothing in the namespace is broken or degraded, or STATUS: ISSUE if anything is broken or degraded (whether or not you fixed it). Then give your normal report.")
fi

running=true
trap 'echo "[ace-holmes] SIGTERM received, exiting"; running=false' TERM INT

echo "[ace-holmes] model=openai/${MODEL_ALIAS} namespace=${NAMESPACE} tools=${TOOL_MODE} remediate=${REMEDIATE} interval=${SCAN_INTERVAL}s notify=${NOTIFY_ENABLED} base=${OPENAI_API_BASE}"
scan=0
while ${running}; do
  scan=$((scan + 1))
  echo "[ace-holmes] === scan ${scan} started $(date -u +%FT%TZ) ==="
  # --bash-always-deny: any bash command not on the allow-list is refused
  # without prompting. stdin from /dev/null: with no terminal HolmesGPT
  # otherwise waits for an approval answer that never comes (observed hang).
  holmes ask "${SCAN_QUERY}" \
    --model="openai/${MODEL_ALIAS}" \
    --config "${HOME}/.holmes/config.yaml" \
    --no-interactive --no-echo --bash-always-deny \
    --max-steps "${MAX_STEPS}" \
    "${EXTRA_ARGS[@]}" \
    --json-output-file "${HOME}/results/scan-${scan}.json" < /dev/null &
  wait $! || echo "[ace-holmes] scan ${scan} failed (exit $?); retrying after the interval"
  echo "[ace-holmes] === scan ${scan} finished $(date -u +%FT%TZ) ==="
  if ${NOTIFY_ENABLED} && [[ -s "${HOME}/results/scan-${scan}.json" ]]; then
    python3 "${NOTIFY_BIN}" scan "${HOME}/results/scan-${scan}.json" || true
  fi
  # Sleep in 1 s steps so SIGTERM ends the pod promptly.
  i=0
  while ${running} && ((i < SCAN_INTERVAL)); do sleep 1; i=$((i + 1)); done
done
