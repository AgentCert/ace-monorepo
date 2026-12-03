# SRE Agent CrewAI

Live Kubernetes incident investigator built with CrewAI and MCP tools. It
produces a structured diagnosis in `agent_output.json` for ITBench-style
evaluation.

## Run paths

| Goal | Entry point |
|---|---|
| Deploy through ACE | Follow [agent onboarding](../../docs/onboarding/02-onboard-an-agent.md) |
| Build the ITBench harness image | From the repository root, run `bash agents/harness/sre-agent-crewai/setup.sh` |
| Run the source directly | From the repository root, run `pip install -e agents/sre-agent-crewai`, then `python -m sre_crewai` |

The local `scripts/ace-bench.py` command does not execute this agent. Its
[`bench.yaml`](../harness/sre-agent-crewai/bench.yaml) marks that pipeline as
retired from the local runner. See the [agents overview](../README.md) and
[harness adapter](../harness/sre-agent-crewai/agent-harness.yaml).

## Direct invocation

With a reachable model proxy and MCP servers:

```bash
python -m sre_crewai \
  --goal "Diagnose the current Kubernetes incident" \
  --model qwen2.5-7b-instruct \
  --workspace-dir /tmp/sre-crewai \
  --output /tmp/sre-crewai/agent_output.json
```

The CLI reads `GOAL` and `MODEL_ALIAS` (or `MODEL`) when the corresponding
flags are absent. With `SCAN_INTERVAL=0` it runs one scan. A positive
`SCAN_INTERVAL` repeats scans; `AGENT_MAX_RUNTIME_SECONDS` bounds the loop.
The [harness adapter](../harness/sre-agent-crewai/agent-harness.yaml) shows
the LiteLLM and MCP endpoints used for a local ITBench invocation.
