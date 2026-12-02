# SRE Agent Comprehensive

Live Kubernetes fault investigator for the ITBench and standard LitmusChaos
fault sets. It uses Kubernetes and Prometheus MCP tools and writes its diagnosis
to `agent_output.json`. The default investigation engine is the native tool
calling loop; set `SRE_AGENT_ENGINE=crewai` to use the CrewAI engine.

## Run paths

| Goal | Entry point |
|---|---|
| Deploy through ACE | Follow [agent onboarding](../../docs/onboarding/02-onboard-an-agent.md) |
| Build the ITBench harness image | From the repository root, run `bash agents/harness/sre-agent-comprehensive/setup.sh` |
| Run the source directly | From the repository root, run `pip install -e agents/sre-agent-comprehensive`, then `python -m sre_comprehensive` |

The local `scripts/ace-bench.py` command does not execute this agent's
`itbench_sre` harness configuration. See the [agents overview](../README.md)
for the supported local benchmark path and the
[harness adapter](../harness/sre-agent-comprehensive/agent-harness.yaml) for the
scenario input and output contract.

## Direct invocation

With a reachable LiteLLM proxy and MCP servers:

```bash
python -m sre_comprehensive \
  --goal "Diagnose the current Kubernetes incident" \
  --model qwen2.5-7b-instruct \
  --namespace otel-demo \
  --workspace-dir /tmp/sre-comprehensive \
  --output /tmp/sre-comprehensive/agent_output.json
```

The CLI also accepts `AGENT_GOAL`, `MODEL_ALIAS` (or `MODEL`), and
`TARGET_NAMESPACE` from the environment. Its default service URLs are
`LITELLM_BASE_URL=http://127.0.0.1:14000`,
`K8S_MCP_URL=http://127.0.0.1:18081/mcp`, and
`PROM_MCP_URL=http://127.0.0.1:31085/mcp`. Set
`SRE_AGENT_LITELLM_API_KEY` for the model proxy when required. Use
`--max-runtime-seconds` or `AGENT_MAX_RUNTIME_SECONDS` to bound a continuing
scan loop; `SCAN_INTERVAL` controls the delay between scans.
