# Benchmarking prerequisites

This document covers the local `python scripts/ace-bench.py flash-agent` path
and records the extra services used by other agent harnesses. Run commands from
the repository root unless a step says otherwise. For platform experiments,
follow [agent onboarding](../docs/onboarding/02-onboard-an-agent.md).

Items are grouped into three sections:

1. [Local flash-agent prerequisites](#1-local-flash-agent-prerequisites)
2. [Harness images](#2-harness-images)
3. [Other agent paths](#3-other-agent-paths)

---

## 1. Local flash-agent prerequisites

### Certifier venv

```bash
python3 -m venv .venv-certifier
.venv-certifier/bin/pip install -r certifier/requirements.txt
```

### Repository submodules

```bash
git submodule update --init --recursive
```

### Model endpoint

The local flash harness reads `OPENAI_BASE_URL` and `MODEL_ALIAS` from the
`env_file` in [`harness/flash-agent/bench.yaml`](harness/flash-agent/bench.yaml).
Point them at a working OpenAI-compatible model endpoint (normally the ACE
LiteLLM proxy). If that proxy is configured to use local Ollama, pull the
matching model first, for example:

```bash
ollama pull qwen2.5:7b-instruct
```

The ACE LiteLLM proxy listens on `:14000` in the default local setup. The model
alias must exist in its configuration. Also provide the API key expected by
that endpoint in the env file.

### Cluster and trace services

The `trace_based` pipeline needs `kubectl` pointed at a cluster with
LitmusChaos CRDs, a reachable Langfuse endpoint, and `engine-*.yaml` files in
`trace_based.engines_dir`. Check the paths and URLs in
[`harness/flash-agent/bench.yaml`](harness/flash-agent/bench.yaml) before running.

---

## 2. Harness images

Most `setup.sh` scripts build an agent Docker image. The local
`ace-bench.py flash-agent` command runs only the flash setup script by default,
unless `--skip-setup` is passed. Run another setup script manually when using
its harness. Add `--install` where supported to install host development
dependencies. The A2A/MCP bridge is an exception: its setup script creates a
venv and no image.

| Agent | Command |
|-------|---------|
| `sre-agent-crewai` | `bash agents/harness/sre-agent-crewai/setup.sh` |
| `sre-agent-comprehensive` | `bash agents/harness/sre-agent-comprehensive/setup.sh` |
| `ciso-agent` | `bash agents/harness/ciso-agent/setup.sh` |
| `sre-agent` | `bash agents/harness/sre-agent/setup.sh` (`--install` requires `uv`) |
| `sre-agent-qwen` | `bash agents/harness/sre-agent-qwen/setup.sh` (shares `sre-agent` image) |
| `flash-agent` | `bash agents/harness/flash-agent/setup.sh` |
| `a2a-mcp-agent` | `bash agents/harness/a2a-mcp-agent/setup.sh` (venv only) |

Resulting local image tags:

| Agent | Image tag |
|-------|-----------|
| `sre-agent-crewai` | `ace-harness/sre-agent-crewai:local` |
| `sre-agent-comprehensive` | `ace-harness/sre-agent-comprehensive:local` |
| `ciso-agent` | `ace-harness/ciso-agent:local` |
| `sre-agent` | `ace-harness/sre-agent:local` |
| `sre-agent-qwen` | `ace-harness/sre-agent:local` (shared) |
| `flash-agent` | `ace-harness/flash-agent:local` |

`uv` (required by `sre-agent`):

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
```

---

## 3. Other agent paths

The `ciso`, `sre`, and `itbench_sre` values in harness `bench.yaml` files are
not runnable with the current local `ace-bench.py`. Their lists below identify
services and data used by those adapters. To deploy an agent on ACE, follow
[agent onboarding](../docs/onboarding/02-onboard-an-agent.md); to run its
source directly, follow the agent's own README.

### Live SRE harnesses (`itbench_sre` configuration)

The `sre-agent-comprehensive`, `sre-agent-crewai`, and `sre-agent-qwen`
harnesses use live cluster services and online MCP tools. Their `bench.yaml`
files describe the historical `itbench_sre` setup; `ace-bench.py` no longer
executes it.

**Infrastructure checklist:**

| What | Why |
|------|-----|
| k3s / kind cluster running with LitmusChaos CRDs installed | Faults are applied via `kubectl apply` |
| `otel-demo` (or equivalent) deployed in-cluster | Gives the agent something to diagnose |
| `kubernetes-mcp-server` reachable at `:18081` | Agent's Kubernetes tool endpoint |
| `prometheus-mcp-server` reachable at `:31085` | Agent's Prometheus tool endpoint |
| LiteLLM proxy running at `:14000` | Routes LLM calls to the configured model |
| Langfuse endpoint | Collects traces for certification |

**Engine + RBAC YAMLs** (`engines_dir` in `bench.yaml`, default `.tmp/mass-execution/`):

For every fault scenario `<fault-name>` the pipeline requires:

```
.tmp/mass-execution/
  engine-<fault-name>.yaml    # ChaosEngine manifest
  rbac-<fault-name>.yaml      # (optional) RBAC for the experiment SA
```

Generate or provide these manifests for the faults you select and place them
in `engines_dir`.

---

### `pipeline: ciso` — ITBench CISO compliance (ciso-agent)

**Infrastructure checklist:**

| What | Command / location |
|------|--------------------|
| Kubernetes cluster (kubeconfig) | Path set in `bench.yaml` under `ciso.kubeconfig` |
| ITBench-Scenarios repo cloned | `git clone https://github.com/IBM/ITBench-Scenarios .tmp/ciso-agent-trial/repos/ITBench-Scenarios` |
| CISO scenario Docker image built | `make -C .tmp/ciso-agent-trial/repos/ITBench-Scenarios/ciso build` |

The resulting scenario image tag is `ciso-task-scenarios:latest`.

---

### Offline snapshot evaluation (sre-agent / Zero)

From `agents/sre-agent`, install the agent's Python dependencies and download
the ITBench-Lite dataset used by the Zero runner. Its own
[installation guide](sre-agent/INSTALL.md) shows smaller scenario selections
for a quick start:

```bash
cd agents/sre-agent
uv sync
uv run hf download \
  ibm-research/ITBench-Lite \
  --repo-type dataset \
  --local-dir ITBench-Lite
```

---

### Local `trace_based` benchmark — flash-agent

| What | Requirement |
|------|-------------|
| Langfuse running | Reachable at `trace_based.langfuse_base_url` (default `:4001`) |
| ChaosEngine YAMLs | In `trace_based.engines_dir` |
| MCP endpoints | Comma-separated list in `trace_based.mcp_urls` |
| `kubectl` on PATH | Pointing at the target cluster |

**Run:**

```bash
python scripts/ace-bench.py flash-agent
```

---
