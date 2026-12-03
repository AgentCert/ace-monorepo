# HolmesGPT in ACE

[HolmesGPT](https://github.com/HolmesGPT/holmesgpt) (CNCF Sandbox, Apache-2.0) is an open-source
AI SRE agent. ACE runs it as an experiment agent next to Flash Agent, so both are benchmarked on
the same app, faults, model and scoring. You can also run it from your terminal, by hand or as a
watcher that spots a broken workload, explains it and fixes it.

| | |
|---|---|
| HolmesGPT version | 0.47.0 (installed unmodified) |
| Default model | `gpt-4o` through ACE's LiteLLM (any LiteLLM alias works) |
| Modes | Diagnose + fix (default) or diagnose only |
| Cluster access | Kubernetes + Prometheus **MCP servers** in the app namespace (same as Flash Agent) |
| Can change | Only the app namespace: 3 MCP tools (scale, update, delete stuck pod) |
| Status | Working end to end on KinD; not yet committed |

---

## 1. How it fits into ACE

```
Chaos Studio experiment
  install app (sock-shop) ─► install agent: holmesgpt chart ─► inject fault ─► cleanup ─► certify
                                   │
                    ┌──────────────┴───────────────┐
                    │ holmesgpt pod                │──MCP──► kubernetes-mcp-server ──► app namespace
                    │  agent:   run.sh loop        │──MCP──► prometheus-mcp-server ──► Prometheus
                    │           every 120 s:       │         (both deployed by the app chart)
                    │           holmes ask "…"     │
                    │  agent-sidecar :4001         │──► LiteLLM ──► gpt-4o / Claude ──► Langfuse trace
                    └──────────────────────────────┘                                      │
                                                                          certifier scores the trace
```

- HolmesGPT is a one-shot CLI (`holmes ask "<question>"`). `run.sh` turns it into the long-running
  agent ACE expects: it reads ACE's agent settings and asks the same question every `SCAN_INTERVAL`
  seconds until the experiment ends.
- Its LLM calls go through the **agent sidecar**, which tags each call with the experiment and run
  ID. That is how the certifier finds them in Langfuse. HolmesGPT needs no change for this.
- It reaches the cluster through the **same Kubernetes and Prometheus MCP servers as Flash Agent**
  (`MCP_URLS`, set by ACE on every run). `run.sh` turns them into HolmesGPT `mcp_servers` with an
  allow-list of tools and switches HolmesGPT's own kubectl/Prometheus toolsets off.
  `HOLMES_TOOL_MODE=kubectl` restores the old path (kubectl + its own ServiceAccount) for
  standalone use.

## 2. Features

| Feature | How |
|---|---|
| Finds the root cause | Kubernetes MCP read tools (`resources_list/get`, `pods_list*`, `pods_log`, `events_list`, `pods_top`, …) + Prometheus MCP (`execute_query`, `execute_range_query`, …) |
| Fixes the fault (Remediate = `true`) | MCP tools `resources_scale`, `resources_create_or_update`, `pods_delete` only (`allowed_tools`). Never `pods_exec`, `pods_run`, `resources_delete`. In kubectl mode: the bash allow-list `kubectl scale/rollout restart/patch/delete pod/set resources` |
| Diagnose only (Remediate = `false`) | Read-only MCP tools only |
| Can't see the answer | Permissions cover the app namespace only, so it can't see the LitmusChaos pods in `litmus`, whose names include the fault. No access to ConfigMaps or Secrets, because the agent's own ConfigMap holds the current fault name |
| The question never names the fault | Default: "Investigate the health of namespace X … find the root cause (and fix it)" |
| Lighter on rate limits | Only the toolsets ACE needs are loaded: about 5.9k prompt tokens per call instead of 8.9k |
| Works with any model | `--model=openai/<LiteLLM alias>`, picked per experiment in Chaos Studio |
| Safe shutdown | Exits within a second when the experiment's cleanup step stops the pod |

## 3. Files

| File | What it is |
|---|---|
| `agents/holmesgpt/Dockerfile` | Image: Python 3.12, kubectl v1.31.4, `holmesgpt==0.47.0`, non-root user |
| `agents/holmesgpt/run.sh` | Wrapper: settings → HolmesGPT config + `holmes ask` loop |
| `agent-charts/charts/holmesgpt/` | Helm chart (copied from Flash Agent: same sidecar, tracing and two-pass install) |
| `agent-charts/charts/agents.chartserviceversion.yaml` | Catalog entry, so "HolmesGPT" appears in Chaos Studio |
| `deploy/images.txt` | `agentcert/holmesgpt-agent:latest` row, so `build-and-push.sh` builds it |
| `scripts/prepare-images.sh` | Builds and loads the image in `local` mode (it isn't on Docker Hub) |
| `scripts/holmes-watch.sh` | CLI watcher: detect → explain → fix → verify |
| `agents/holmesgpt/notify.py` | Webhook notifications (Slack-style or JSON) for the agent and the watcher; stdlib only |
| `agents/holmesgpt/tests/test_notify.py` | Tests for it, including the real `run.sh` loop (`python3 -m unittest discover -s agents/holmesgpt/tests`) |

## 4. Settings (Chaos Studio → agent step)

| Setting | Key | Default | Notes |
|---|---|---|---|
| LLM model | `MODEL_ALIAS` | Platform default (`FLASH_AGENT_MODEL` in `.env`) | Pick it explicitly when you benchmark |
| Remediate | `HOLMES_REMEDIATE` | `true` | `false` = diagnose only |
| Investigation interval | `SCAN_INTERVAL` | `120` s | One investigation uses about 30–45k tokens |
| Max steps | `HOLMES_MAX_STEPS` | `15` | LLM/tool rounds per investigation |
| Investigation question | `SCAN_QUERY` | empty = default question | Never name the injected fault |
| Tool path | `HOLMES_TOOL_MODE` | empty = `mcp` when `MCP_URLS` is set | `kubectl` = HolmesGPT's own toolsets (standalone) |

Not shown in the UI (chart values): `MCP_URLS` (ACE sets it per run), `HOLMES_MCP_REMEDIATION_TOOLS`,
and for kubectl mode `HOLMES_REMEDIATION_ALLOW`, `PROMETHEUS_URL`; plus `TOOL_MEMORY_LIMIT_MB=4096`.

---

## 5. Set up (once per cluster)

You need the ACE KinD cluster running (`./scripts/setup.sh --deploy`) and `gpt-4o` working in LiteLLM.

**5.1 Experiments must use the locally built installer.** The Docker Hub installer has no HolmesGPT
chart. In `.env`:
```
INSTALL_AGENT_IMAGE_SOURCE=local
INSTALL_AGENT_IMAGE_PULL_POLICY=Never
SRE_AGENTS_IMAGE_SOURCE=local
```

**5.2 Build and load everything.** Either the normal way:
```bash
./scripts/setup.sh --restart --local-build
```
or just the three images HolmesGPT needs (faster):
```bash
./scripts/build-and-push.sh --local --only '^agentcert/(holmesgpt-agent|agentcert-install-agent)'
( source scripts/lib/registry.sh && hub_bundle_build "$PWD" agentcert/ace-hub-bundle:local -t agentcert/ace-hub-bundle:local )
for img in agentcert/holmesgpt-agent:latest agentcert/agentcert-install-agent:latest agentcert/ace-hub-bundle:local; do
  TMPDIR=$HOME/.cache kind load docker-image "$img" --name "$(kind get clusters | head -1)"
done
kubectl -n ace rollout restart deploy/graphql     # only when no experiment is running
```

| Image | Why it's needed |
|---|---|
| `agentcert/holmesgpt-agent` | The agent itself |
| `agentcert/agentcert-install-agent` | Contains the Helm charts the install step uses |
| `agentcert/ace-hub-bundle:local` | Contains the catalog Chaos Studio's agent list reads (graphql loads it at start) |

`TMPDIR` points `kind load` at a disk with space. On the shared host the root disk can be full.

**5.3 Check:**
```bash
kubectl -n ace exec deploy/graphql -c graphql -- ls /repo/agent-charts/charts/ | grep holmesgpt
kubectl -n ace exec deploy/graphql -c graphql -- printenv INSTALL_AGENT_IMAGE_PULL_POLICY   # Never
```

---

## 6. Run it in an experiment (benchmark)

1. Chaos Studio → **new experiment**, e.g. `holmes-gpt4o-scaledzero`. Use a new experiment for
   each agent + model: a certificate covers every run of its experiment.
2. App `sock-shop`, fault e.g. `scaled-to-zero-kubernetes-workload`.
3. Agent step: **HolmesGPT**, LLM model `gpt-4o`, Remediate `true`.
4. Run it, then watch:
```bash
kubectl get wf -n litmus -w                                       # install-agent → Succeeded
kubectl -n sock-shop get pod -l app=holmesgpt                     # 2/2 Running
kubectl -n sock-shop logs deploy/holmesgpt -c agent -f | grep -E "ace-holmes|Executing bash|scale|patch"
kubectl -n sock-shop get deploy | awk '$2 ~ /^0\//'               # what the fault broke
```

| Log line | Meaning |
|---|---|
| `remediate=true` (first line) | Fix mode is on |
| `=== scan N started / finished` | One investigation |
| `Executing bash command: kubectl get …` | Investigating |
| `Executing bash command: kubectl scale …` | **Fixing** |
| `scan N failed` | See troubleshooting |

Read a scan's full answer:
```bash
P=$(kubectl -n sock-shop get pod -l app=holmesgpt -o name | head -1)
kubectl -n sock-shop exec $P -c agent -- python3 -c \
  "import json;print(json.load(open('/home/holmes/results/scan-2.json'))['result'])"
```

5. After the run, certification starts automatically. Then compare it with Flash Agent:
```bash
source ~/.venvs/bench/bin/activate
python scripts/benchmark_export.py \
  --mongo-uri "mongodb://admin:$(grep ^MONGODB_PASSWORD= .env | cut -d= -f2-)@localhost:27017/?authSource=admin&directConnection=true" \
  --certifier-model gpt-4o --since <date of your runs> --report-dir reports/holmes-vs-flash
```
`reports/holmes-vs-flash/leaderboard.md` has one row per agent, model and fault. Run Flash Agent
on the same faults and model for a fair comparison.

---

## 7. Use it from the CLI

**7.1 Install (once, sudo not needed):**
```bash
python3.12 -m venv ~/.venvs/holmes
~/.venvs/holmes/bin/pip install holmesgpt==0.47.0
```

**7.2 Point it at ACE's LiteLLM** (every new terminal):
```bash
source ~/.venvs/holmes/bin/activate
cd ~/ace-monorepo
export OPENAI_API_BASE=http://localhost:14000/v1
export OPENAI_API_KEY=$(grep ^LITELLM_MASTER_KEY= .env | cut -d= -f2-)
export TOOL_MEMORY_LIMIT_MB=4096
```

**7.3 Ask a question (read-only):**
```bash
holmes ask "Investigate the health of the sock-shop namespace and give the root cause of any problem." \
  --model=openai/gpt-4o --no-interactive --bash-always-deny --log-costs < /dev/null
```

| Flag | Why |
|---|---|
| `--model=openai/gpt-4o` | Any LiteLLM alias, with `openai/` in front |
| `--no-interactive` | Answer once and exit |
| `--bash-always-deny` | Refuse any shell command not on an allow-list (here: none) |
| `< /dev/null` | **Required.** Without it HolmesGPT waits for keyboard input and looks frozen |
| `--log-costs` | Prints tokens and cost |

sock-shop only exists **while an experiment runs**. Between runs, ask about a namespace that
always exists (`litmus`, `ace`), or HolmesGPT will correctly say there's nothing there.

**7.4 Watch and fix: `scripts/holmes-watch.sh`.** Alerts you when something breaks, explains why,
fixes it, and confirms:
```bash
./scripts/holmes-watch.sh -n sock-shop                    # diagnose + fix, gpt-4o, every 5 s
./scripts/holmes-watch.sh -n sock-shop --diagnose-only    # explain only, change nothing
./scripts/holmes-watch.sh -n sock-shop -m claude-haiku-5-5 -i 10
```
It checks with plain `kubectl` (free) for: a workload scaled below where it started, pods not
ready, a Service with no backing pods, and new Warning events. Only when something changes does
it call HolmesGPT, with the same 5-command allow-list as the agent. Example (tested):
```
[11:21:50] PROBLEM detected in watch-test:
    - Deployment/carts: desired replicas dropped 2 -> 0
    - service/carts: no ready endpoints
[11:21:50] asking HolmesGPT (gpt-4o) ...
    Running tool #4 bash: kubectl scale deployment carts -n watch-test --replicas=2
    AI: Root cause … Deployment/carts had .spec.replicas=0 … Service/carts had no ready endpoints …
[11:22:14] RESOLVED: namespace watch-test has no problems now.
```
Start it after `install-application` has finished (so sock-shop exists). **Don't run it during a
HolmesGPT or Flash Agent benchmark run**: it would fix the fault before the agent under test does,
and it shares the model's rate limit.

| | Agent in an experiment | `holmes-watch.sh` |
|---|---|---|
| Use for | Benchmarking (certified, comparable) | Demos and day-to-day ops |
| Notices a fault | Within one interval (120 s) | Within 5 s |
| In the certificate | Yes | No |

---

### 7.5 Notifications (optional)

Off by default. Set a webhook URL and HolmesGPT posts three kinds of message: **issue detected**,
**fixed** (with the exact commands it ran) and **resolved**.

| Where | How to turn it on |
|---|---|
| CLI watcher | `export NOTIFY_WEBHOOK_URL=<webhook>` then `./scripts/holmes-watch.sh -n sock-shop` |
| Agent in a pod (Helm install, outside an ACE experiment) | `helm install holmesgpt agent-charts/charts/holmesgpt -n <ns> --set-string agent.secret.NOTIFY_WEBHOOK_URL=<webhook>` |

Settings (chart `agent.config`, or env for the watcher): `NOTIFY_ON` = `issue` (default: issues, fixes
and recovery), `fix` (fixes and recovery only) or `always` (every scan); `NOTIFY_FORMAT` = `slack`
(default, `{"text": ...}`: Slack, Mattermost and most chat webhooks) or `json` (structured event with
`event`, `namespace`, `changes`); `NOTIFY_COOLDOWN_SECONDS` (default 300) spaces out repeated "issue"
messages while a problem stays open. Fix messages are never throttled.

How it decides: whether HolmesGPT **changed** something is read from the scan's own tool calls (a
successful scale, patch or update), not from its wording. Whether a scan found a problem comes from a
`STATUS: HEALTHY|ISSUE` first line the agent is asked to write. That instruction is added to the system
prompt only when notifications are on, so **keep them off for benchmark runs**.

Security: the URL is a credential. It is stored only in the chart's Secret (never the ConfigMap), read
from the environment (not a command-line flag, so it stays out of `ps`), and never printed or logged;
a failed post logs only the HTTP code. A failing webhook never stops the agent. ACE experiments cannot
set secrets from Chaos Studio, so notifications are for non-benchmark use.

Messages go to chat, not into any ticketing flow. For production incident intake, HolmesGPT's own
`holmes investigate alertmanager|pagerduty|opsgenie|jira|github` commands and `--destination slack`
are the supported route; this wrapper only adds a lightweight notice for ACE-style polling.

## 8. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `install-agent` fails within ~10 s | The workflow pulled the Docker Hub installer (no holmesgpt chart). `kubectl get events -n litmus` shows "Successfully pulled image …install-agent" | Section 5.1, then reload the installer image (5.2) |
| Pod `ImagePullBackOff` | `agentcert/holmesgpt-agent` isn't loaded into KinD | Section 5.2 |
| `Bearer Token has expired` in the trace | Model is Claude and the Bedrock key expired (also happens via "Platform default") | Pick `gpt-4o`, or refresh with `./scripts/bedrock-portal-creds.sh` |
| Many `429` / "No deployments available" | Azure tokens-per-minute quota | LiteLLM now retries 429s without cooldown; for 30-run benchmarks raise the quota |
| CLI hangs with no output | Missing `< /dev/null` | Add it |
| "Tool command was OOM killed" | HolmesGPT's 800 MB tool memory default | `TOOL_MEMORY_LIMIT_MB=4096` |
| `Unsupported parameter: 'max_tokens'` | The `gpt-4o` alias is a GPT-5.1 deployment | `.env` `LITELLM_AZURE_CHAT_MODEL=azure/gpt5_series/gpt4o` |
| Investigates but doesn't fix | Nothing depends on the broken workload, so it judges the state intentional and only suggests the fix | Expected; in sock-shop the dependent services fail and it acts |
| Certificate detection 0 | Usually no working model during the run | Check LiteLLM: `kubectl -n ace logs deploy/litellm --since=10m \| grep -c "200 OK"` |

## 9. Known limits

- **Fault-name exposure (all MCP agents):** the app chart's Kubernetes MCP server can read ConfigMaps in
  the app namespace, including the agent's own `<agent>-metadata` ConfigMap, which holds
  `CURRENT_FAULT_NAME`. Flash Agent has the same exposure. Fix in the app chart (drop ConfigMap
  read from the MCP server's Role, or move the field) before final benchmarks.
- **Langfuse:** experiment runs give one trace per run (the sidecar sets the trace id). CLI and
  `holmes-watch.sh` calls bypass the sidecar, so each LLM call there is its own `litellm-acompletion`
  trace; that is expected and not part of any certification.

- Fix commands are limited to the allow-list. A fault that needs anything else (e.g. deleting a
  ResourceQuota) can be diagnosed but not fixed, unless you extend `HOLMES_REMEDIATION_ALLOW`
  and `rbac.remediationRules` together.
- It uses more tokens than Flash Agent: its tool list is sent with every LLM call.
- The image isn't published to Docker Hub, so `local` image sources are required (section 5.1).
- Change history and the reasoning behind each decision: `docs_2/OPEN_WEIGHT_CERTIFICATION_HANDOFF.md`
  §156–§161.
