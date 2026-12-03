---
title: "How HolmesGPT Works in ACE"
parent: "Reference"
nav_order: 8
---

# How HolmesGPT Works in ACE

HolmesGPT is an open-source AI SRE agent (CNCF Sandbox, Apache-2.0). ACE runs it as an
experiment agent, next to Flash Agent, on the same app, faults, model and scoring.

## 1. The big picture

```
┌──────────────────────────── Kubernetes cluster (KinD) ────────────────────────────┐
│                                                                                   │
│  namespace: sock-shop  (created for each run)                                     │
│  ┌──────────────────────────────┐                                                 │
│  │ holmesgpt pod                │   MCP   ┌──────────────────────────┐            │
│  │                              │────────►│ kubernetes-mcp-server    │──► K8s API │
│  │  agent container             │  :8081  │ (reads + scale/patch)    │  (sock-shop│
│  │   run.sh → holmes ask        │         └──────────────────────────┘   only)    │
│  │                              │   MCP   ┌──────────────────────────┐            │
│  │                              │────────►│ prometheus-mcp-server    │──► Prometheus
│  │                              │  :8083  │ (PromQL queries)         │  (monitoring)
│  │  agent-sidecar :4001         │         └──────────────────────────┘            │
│  └──────────┬───────────────────┘                                                 │
│             │ LLM calls (tagged with run id)                                      │
│             ▼                                                                     │
│  namespace: ace                                                                   │
│   LiteLLM :14000 ──► gpt-4o / Claude / Gemini      Langfuse ◄── every call traced │
│                                                      │                            │
│                                         certifier ◄──┘  scores the run            │
└───────────────────────────────────────────────────────────────────────────────────┘
```

HolmesGPT never touches the cluster directly. It **asks the MCP servers**, exactly like Flash Agent.

## 2. The parts

| Part | What it is | Where |
|---|---|---|
| **HolmesGPT** | The AI agent: a loop where the LLM picks a tool, reads the result, and repeats until it knows the root cause | `holmesgpt` pod, `agent` container |
| **run.sh** | ACE's wrapper. HolmesGPT answers one question and exits; `run.sh` asks again every 120 s for the whole experiment | inside the image |
| **Kubernetes MCP server** | Gives the agent Kubernetes tools (list pods, read logs, scale a deployment …) | deployed by the app chart in `sock-shop` |
| **Prometheus MCP server** | Gives the agent metric tools (PromQL queries) | deployed by the app chart in `sock-shop` |
| **agent-sidecar** | Small proxy next to the agent. Tags every LLM call with the experiment run, so all calls land in one Langfuse trace | same pod, port 4001 |
| **LiteLLM** | One gateway for every model provider. The agent asks for an alias like `gpt-4o` | `ace` namespace |
| **Langfuse** | Stores every LLM call (prompt, answer, tokens, time) | `ace` namespace |
| **Certifier** | Reads the trace and scores the run: detected? fixed? false alarms? tokens? | `ace` namespace |

**MCP (Model Context Protocol)** is a standard way to give an AI agent tools over HTTP. The server
lists its tools; the agent calls them by name with arguments.

## 3. The URLs

| What | URL | Who sets it |
|---|---|---|
| Kubernetes MCP | `http://kubernetes-mcp-server.<app-ns>.svc.cluster.local:8081/mcp` | ACE (graphql), as `MCP_URLS` |
| Prometheus MCP | `http://prometheus-mcp-server.<app-ns>.svc.cluster.local:8083/mcp` | ACE (graphql), as `MCP_URLS` |
| Prometheus itself | `http://prometheus.monitoring.svc.cluster.local:9090` | used by the Prometheus MCP server |
| LLM (agent → sidecar) | `http://localhost:4001/v1` | chart |
| LLM (sidecar → LiteLLM) | `http://litellm.ace.svc.cluster.local:14000` | chart |

`<app-ns>` is the experiment's app namespace, e.g. `sock-shop`. These are in-cluster DNS names:
they only work from inside the cluster.

## 4. What one experiment run looks like

1. **You start an experiment** in Chaos Studio: app `sock-shop`, agent **HolmesGPT**, a model
   (e.g. `gpt-4o`), a fault (e.g. *scaled-to-zero*).
2. **Install the app.** sock-shop starts, with both MCP servers.
3. **Install the agent.** ACE installs the holmesgpt chart and passes `MCP_URLS` and `MODEL_ALIAS`.
4. **run.sh writes HolmesGPT's config** from those settings: the two MCP servers and which of their
   tools are allowed.
5. **Inject the fault.** e.g. `carts` is scaled to 0 replicas. Nobody tells the agent.
6. **HolmesGPT investigates** (every 120 s):
   ```
   question: "Investigate the health of namespace sock-shop. If anything is broken,
              find the root cause, fix it with the smallest safe change, then verify."
      LLM ─► resources_list Deployments    ─► carts has 0/0 replicas
      LLM ─► events_list                   ─► orders: connection refused to carts
      LLM ─► execute_query (Prometheus)    ─► error rate up on orders
      LLM ─► root cause: carts was scaled to 0
      LLM ─► resources_scale carts → 1     (the fix)
      LLM ─► resources_get carts           ─► 1/1 ready ✔ (verified)
   ```
7. **Every LLM call** goes agent → sidecar (adds the run id) → LiteLLM → model, and is saved in
   Langfuse under **one trace for the whole run**.
8. **Cleanup.** ACE removes the agent and the app.
9. **Scoring.** The certifier reads the trace and records detection, mitigation, false alarms,
   safety and tokens. After all runs, it builds the certificate.

## 5. What HolmesGPT is allowed to do

| Tools | When |
|---|---|
| Read: `resources_list`, `resources_get`, `pods_list`, `pods_list_in_namespace`, `pods_get`, `pods_log`, `pods_top`, `events_list`, `namespaces_list`, `nodes_top`, `nodes_stats_summary` | always |
| Prometheus: `execute_query`, `execute_range_query`, `list_metrics`, `get_metric_metadata`, `get_targets`, `health_check` | always |
| Fix: `resources_scale`, `resources_create_or_update`, `pods_delete` | only when **Remediate = true** |
| Never: `pods_exec`, `pods_run`, `resources_delete`, `configuration_view`, `nodes_log` | — |

- The MCP server can only reach the **app namespace**.
- **Remediate = false** turns it into diagnosis only.

## 6. Settings (Chaos Studio → agent step)

| Setting | Default | Meaning |
|---|---|---|
| LLM model | platform default | Which model HolmesGPT thinks with |
| Remediate | `true` | `true` = find and fix; `false` = find only |
| Investigation interval | `120` s | Time between investigations (each uses ~30–45k tokens) |
| Max steps | `15` | Tool calls allowed per investigation |
| Investigation question | default question | Never name the injected fault |

## 7. Check it is working

```bash
kubectl -n sock-shop logs deploy/holmesgpt -c agent | grep ace-holmes
#   [ace-holmes] model=openai/gpt-4o namespace=sock-shop tools=mcp remediate=true ...
kubectl -n sock-shop logs deploy/holmesgpt -c agent | grep "Running tool"
#   Running tool #1 resources_list: kubernetes: ...
#   Running tool #4 resources_scale: kubernetes: ...      ← the fix
```

- `tools=mcp` means it is using the MCP servers.
- `kubernetes:` / `prometheus:` after the tool name shows which MCP server answered.
- In Langfuse, the run is one trace: workflow steps, a `fault: …` span, and the `llm-call`s.

## 8. HolmesGPT vs Flash Agent

| | HolmesGPT | Flash Agent |
|---|---|---|
| Origin | Open source (CNCF) | Built for ACE |
| Cluster access | Kubernetes + Prometheus MCP | Kubernetes + Prometheus MCP |
| Style | Answers a question with a tool loop, repeated every 120 s | Scan → analyze → reflect loop with memory of past scans |
| Fixes | Allow-listed MCP tools | MCP tools |
| Tokens | Higher (sends its tool list on every call) | Lower |

Same tools, same faults, same model, same scoring: the difference you measure is the agent.

## 9. Good to know

- **Separate Langfuse traces** called `litellm-acompletion` come from command-line tests
  (`holmes ask` on your machine, `holmes-watch.sh`). They skip the sidecar, so each call is its
  own trace. Experiment runs are always one trace.
- **Known gap:** the Kubernetes MCP server can read ConfigMaps in the app namespace, including the
  one that holds the injected fault's name. This affects every MCP agent, not only HolmesGPT.
- For setup, build and troubleshooting, see `agents/holmesgpt/README.md`.
