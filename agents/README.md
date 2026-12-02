# Agents

This directory contains agent implementations and ITBench harness adapters used by
ACE. See [agent capabilities](CAPABILITIES.md) for each implementation's scope and
[agent onboarding](../docs/onboarding/02-onboard-an-agent.md) for platform deployment.

---

## Agent implementations

These agent directories are tracked as regular files in this repository. They
are **not** Git submodules; the actual submodules are listed in [`.gitmodules`](../.gitmodules).

| Directory | Purpose | Origin |
|-----------|------|----------|
| [`ciso-agent/`](ciso-agent/README.md) | CISO compliance and policy agent | [ITBench CISO agent](https://github.com/itbench-hub/ITBench-CISO-CAA-Agent) |
| [`sre-agent/`](sre-agent/README.md) | Zero runner and offline ITBench-Lite evaluation tools | [ITBench SRE agent](https://github.com/itbench-hub/ITBench-CISO-SRE-FinOps-Agent) |
| [`flash-agent/`](flash-agent/README.md) | Kubernetes scan and watch agent | AgentCert |
| [`sre-agent-comprehensive/`](sre-agent-comprehensive/README.md) | Live SRE investigator | ACE |
| [`sre-agent-crewai/`](sre-agent-crewai/README.md) | Live CrewAI SRE investigator | ACE |

## Running a local benchmark

`scripts/ace-bench.py` is a local development tool for the `trace_based`
flash-agent pipeline. The `ciso`, `sre`, and `itbench_sre` pipelines are no longer
implemented by this script; run platform experiments through the LitmusChaos
workflow in AgentCert. See [agent onboarding](../docs/onboarding/02-onboard-an-agent.md).

```bash
python scripts/ace-bench.py flash-agent
```

To limit the number of fault engine files selected:

```bash
python scripts/ace-bench.py flash-agent --skip-setup --runs 5
```

Its artefacts (scenario results, metrics docs, certification JSON + PDF) are
written to `.tmp/bench/flash-agent/` by default. See
[prerequisites](PREREQUISITES.md) before running it.

Full flag reference:

| Flag | Effect |
|------|--------|
| `--output-dir DIR` | Override the output directory |
| `--runs N` | Limit the number of fault engine files selected |
| `--resume` | Continue a previous run — skip scenarios whose results already exist |
| `--skip-setup` | Do not re-run `setup.sh` (use when the harness image is already built) |
| `--skip-scenarios` | Skip agent execution and use existing metrics docs |
| `--skip-certifier` | Run only the scenario phase; stop before PDF generation |

---

## ACE harness (`harness/`)

The `harness/` directory contains adapters that implement the ITBench harness
protocol. Each setup script builds a local image or installs an adapter runtime;
it does not run a benchmark by itself.

| Directory | Contents |
|-----------|----------|
| `harness/ciso-agent/` | `setup.sh` · `agent-harness.yaml` · `bench.yaml` |
| `harness/sre-agent/` | `setup.sh` · `agent-harness.yaml` · `bench.yaml` |
| `harness/flash-agent/` | `setup.sh` · `agent-harness.yaml` · `bench.yaml` |
| `harness/sre-agent-comprehensive/` | `setup.sh` · `agent-harness.yaml` · `bench.yaml` |
| `harness/sre-agent-crewai/` | `setup.sh` · `agent-harness.yaml` · `bench.yaml` |
| `harness/sre-agent-qwen/` | `setup.sh` · `agent-harness.yaml` · `bench.yaml` |
| `harness/a2a-mcp-agent/` | A2A bridge, `setup.sh` · `agent-harness.yaml` |

See [`harness/README.md`](harness/README.md) for the `scenario_data.json`
schemas expected by each agent.

---

## Requirements for adding a new agent

To add an adapter for the local `ace-bench.py` runner, create the files below
under `agents/harness/<agent-name>/`. Its `bench.yaml` must use
`pipeline: trace_based`; other pipeline values are not supported by this script.
For a generic A2A/MCP adapter, use the existing
[`harness/a2a-mcp-agent/`](harness/a2a-mcp-agent/) bridge instead.

### 1. `setup.sh`

A shell script that builds the local harness image or installs adapter runtime
dependencies. The local runner calls it by default (skip with `--skip-setup`).

See [`harness/flash-agent/setup.sh`](harness/flash-agent/setup.sh) for the
current local runner's image build and optional `--install` pattern.

Requirements:
- Must be idempotent (safe to run multiple times).
- Must not install into the system Python or the certifier venv.

### 2. `agent-harness.yaml`

Defines the bash command that runs one agent invocation.

```yaml
path_to_data_provided_by_scenario: /tmp/agent/scenario_data.json
path_to_data_pushed_to_scenario:   /tmp/agent/agent_data.tar
run:
  command: ["/bin/bash"]
  args:
    - -c
    - |
      # ... bash script body ...
```

**Harness contract (must be respected):**

| What | Path |
|------|------|
| Input: scenario description | `/tmp/agent/scenario_data.json` |
| Output: all agent artefacts | `/tmp/agent/agent_data.tar` (tar of a staging directory) |

The harness script must:
1. Read `/tmp/agent/scenario_data.json` and extract whatever fields it needs.
2. Run the agent with a timeout (use `timeout <N>` or equivalent).
3. Tar all output artefacts to `/tmp/agent/agent_data.tar`.
4. Exit 0 on success; non-zero exits are recorded but do not abort the benchmark.

For a local `trace_based` run, the runner loads environment variables from the
`env_file` listed in `bench.yaml` and passes them to the harness.

### 3. `bench.yaml`

Pipeline configuration used by the local `scripts/ace-bench.py` runner only for
`trace_based`. Existing configs for other pipeline values remain for their
ITBench/platform adapters and are not executable by this script.

#### Required top-level fields

```yaml
agent_id:    <string>   # short identifier used in certifier reports
agent_name:  <string>   # human-readable name
pipeline:    trace_based
```

#### Optional top-level fields

```yaml
env_file: <path>        # key=value file whose contents are injected into the harness env
                        # path is relative to the repo root or absolute
certifier:
  venv: <path>          # path to the certifier venv (default: .venv-certifier)
  runs_per_fault: <int> # passed to the certifier (default: 5)
```

#### Existing pipeline configurations

The following `ciso` and `sre` fields describe older harness configurations.
They are not a schema for the current local runner.

**`pipeline: ciso`** — ITBench CISO compliance scenarios (Docker-based lifecycle)

```yaml
ciso:
  scenario_image: <docker-image>      # image that exposes make inject_fault / evaluate / revert / get
  scenarios_repo: <path>              # path to the ITBench-Scenarios/ciso checkout
  kubeconfig:     <path>              # kubeconfig for the target cluster
  plan:
    - dir:  <scenario-dir-name>       # directory name inside scenarios_repo
      type: <human-label>             # used in certifier report
      runs: <int>                     # independent runs for pass-rate estimation
```

Prerequisites:
- Docker must be installed; `sudo docker run` must work.
- A Kubernetes cluster reachable from the kubeconfig.
- The scenario Docker image must be built: `make -C .tmp/ciso-agent-trial/repos/ITBench-Scenarios/ciso build`.

**`pipeline: sre`** — ITBench SRE incident-diagnosis (offline snapshot evaluation)

```yaml
sre:
  snapshots_dir:           <path>    # directory of ITBench-Lite snapshot subdirs (Scenario-N/)
  model:                   <string>  # LiteLLM model string, e.g. "openai/qwen2.5-7b-instruct"
  prompt_file:             <string>  # prompt filename (relative to zero/zero-config/prompts/)
  goal_template:           <string>  # goal text injected into scenario_data.json
  per_scenario_timeout_s:  <int>     # default 1200
```

Prerequisites:
- ITBench-Lite snapshots downloaded:
  ```bash
  cd agents/sre-agent
  uv run hf download ibm-research/ITBench-Lite --repo-type dataset --local-dir ITBench-Lite
  ```
- `uv` installed (`pip install uv`).

**`pipeline: trace_based`** — LitmusChaos fault injection + Langfuse trace collection

```yaml
trace_based:
  engines_dir:       <path>    # directory of engine-<fault>.yaml (+ optional rbac-<fault>.yaml)
  langfuse_base_url: <url>     # checked for connectivity before running (default: http://127.0.0.1:4001)
  mcp_urls:          <string>  # comma-separated MCP endpoint URLs
  scan_query:        <string>  # passed to the agent as scan_query
  agent_timeout_s:   <int>     # default 600
```

Prerequisites:
- Running k3s/k8s cluster with LitmusChaos CRDs installed.
- Langfuse service running and reachable at `langfuse_base_url`.
- ChaosEngine YAML files in `engines_dir`.
- `kubectl` on PATH and pointing at the target cluster.

---

## Certifier venv

The certifier pipeline runs inside a dedicated Python venv.
Create it once:

```bash
python3 -m venv .venv-certifier
.venv-certifier/bin/pip install -r certifier/requirements.txt
```

The venv path can be overridden per-agent in `bench.yaml` under `certifier.venv`.
