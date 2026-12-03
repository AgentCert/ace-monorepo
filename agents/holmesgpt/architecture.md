# HolmesGPT in ACE — Architecture & Flow

![HolmesGPT in ACE Architecture](./holmesgpt-ace-architecture.svg)

## What It Does

HolmesGPT (`v0.47.0`, unmodified CNCF Sandbox project) runs inside ACE as an autonomous Kubernetes SRE agent. Instead of talking to the cluster with its own `kubectl`, it uses the exact same **Kubernetes and Prometheus MCP servers** and **Langfuse tracing pipeline** as ACE's native agents (`sre-agent-comprehensive`, `sre-agent-crewai`, `flash-agent`).

---

## Step-by-Step Execution Flow

1. **Experiment Setup (Chaos Studio + Argo)**:
   * ACE deploys the target app (`sock-shop`) along with `kubernetes-mcp-server` (`:8081`) and `prometheus-mcp-server` (`:8083`).
   * ACE deploys the `holmesgpt` Helm chart (`agent-charts/charts/holmesgpt/`) and passes `MCP_URLS`, `MODEL_ALIAS`, `AGENT_SCOPE_NAMESPACE`, `SCAN_INTERVAL`, and `HOLMES_REMEDIATE`.
   * Argo injects the fault (e.g., `carts-db` Deployment scaled to `0` replicas).
2. **Loop & Config Generation (`agents/holmesgpt/run.sh`)**:
   * `holmes ask` is a one-shot CLI, so `run.sh` loops it every `SCAN_INTERVAL` seconds (`60 s` or `120 s`).
   * On startup, `run.sh` generates `~/.holmes/config.yaml`:
     * Disables unused built-in toolsets (`kubernetes/core`, `openshift/*`, `aks/*`, `argocd/*`, `bash`, etc.), reducing prompt size from `~8.9k` to `~5.9k` tokens per call.
     * Registers the two app MCP servers over `streamable-http` with an explicit tool allow-list (blocking `pods_exec`, `pods_run`, `resources_delete`, `configuration_view`, `nodes_log`).
3. **Investigate & Remediate (`holmes ask`)**:
   * HolmesGPT's LLM calls MCP read tools (`resources_list`, `pods_list_in_namespace`, `events_list`, `pods_log`, PromQL) to diagnose the root cause (`carts-db` at `0` replicas).
   * When `HOLMES_REMEDIATE=true`, it calls `resources_scale` (`0 → 1`) and re-checks pods to verify recovery.
4. **Single-Trace Observability (`agent-sidecar` → LiteLLM → Langfuse)**:
   * All LLM requests go to `http://localhost:4001/v1` (`agent-sidecar/proxy.py`).
   * The sidecar reads `NOTIFY_ID` from `/etc/agent/metadata` and stamps `metadata.trace_id = NOTIFY_ID` onto every request before forwarding to `LiteLLM` (`:14000`).
   * Langfuse groups every `llm-call` and Argo workflow span into **one trace**, which the **ACE Certifier** scores on Detection, Mitigation, Time-to-Fix, Hallucination, and RAI/Security.
5. **Local CLI Single-Trace Mode (`scripts/holmes-env.sh`)**:
   * Running `source scripts/holmes-env.sh && ask "..."` starts a temporary local `agent-sidecar/proxy.py` instance with a unique `cli-holmes-*` `NOTIFY_ID`, ensuring ad-hoc terminal investigations also appear as a single trace in Langfuse (read-only via `--bash-always-deny`).
