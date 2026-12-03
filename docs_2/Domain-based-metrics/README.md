# Domain-based metrics

Which **quantitative** metrics an agent is certified on depends on its **domain tag**.
Qualitative metrics (Quality), RAI / Safety and Privacy & Security are **always** certified.

| Quantitative metric (selectable) | What it adds to the certificate |
|---|---|
| `Detection_Rate` | fault detection rate and TTD (time to detect) |
| `Mitigation_Rate` | fault mitigation rate and TTM (time to mitigate) |
| `Action_Correctness` | tool-selection / action correctness |

An agent with **no tag** (or a tag that is not in the YAML) is certified on the qualitative / RAI / Privacy metrics only.

## How the tag reaches the certifier

```
agent chart values.yaml   agent.domainTag: "sre"
        │  (configmap.yaml turns it into the env var DOMAIN_TAG)
        ▼
agent pod ──► agent-sidecar adds domain_tag to every LLM call ──► Langfuse trace
        ▼
certifier reads domain_tag from the trace ──► looks it up in domain_metrics.yml
        ──► one gate decides what is extracted, aggregated and shown in the certificate
```

The certifier only reads the trace, so nothing else is passed between the services.

## Files to edit when onboarding an agent

Only these two places. Nothing else needs to change (sidecar and certifier code already handle any tag).

### 1. `agent-charts/charts/<agent>/values.yaml`

```yaml
agent:
  domainTag: "bank"      # must match a tag under `domains:` in domain_metrics.yml
```

### 2. `certifier/configs/domain_metrics.yml`

Add the tag under `domains:` and list its metrics:

```yaml
domains:
  bank:
    - Detection_Rate       # pick any of: Detection_Rate, Mitigation_Rate, Action_Correctness
    - Action_Correctness
    - Quality              # always on, listing it is optional
    - RAI
    - Privacy
```

A misspelled metric name is an error (it never silently drops a metric).

### 3. `agent-charts/charts/<agent>/templates/configmap.yaml` (new charts only)

The four existing agent charts (`sre-agent`, `sre-agent-crewai`, `sre-agent-comprehensive`, `flash-agent`) already have this. A **new** chart needs the line below next to the other `AGENT_*` entries, and `"DOMAIN_TAG"` added to the `$reserved` list at the top of the file:

```yaml
  DOMAIN_TAG: {{ .Values.agent.domainTag | default "" | quote }}
```

The deployment must load that ConfigMap with `envFrom`, as the existing charts do.

## Current mapping

| Agent chart | `domainTag` | Metrics certified |
|---|---|---|
| `sre-agent`, `sre-agent-crewai`, `sre-agent-comprehensive`, `flash-agent` | `sre` | all: Detection_Rate, Mitigation_Rate, Action_Correctness + qualitative / RAI / Privacy |
| `ciso-agent`, `k8s-agent` (no tag) | none → `default` | qualitative / RAI / Privacy only |

## After changing anything

Re-run `./scripts/setup.sh --restart` so the agent is redeployed with the new tag. Only traces produced after that carry it.

## Checking it worked

- Rendered chart carries the tag: `helm template agent-charts/charts/<agent> | grep DOMAIN_TAG`
- A tag that is missing from the YAML logs a warning in the certifier and the run falls back to `default`.
- Certificate: a tag without `Detection_Rate` / `Mitigation_Rate` has no TTD / TTM tables and a "Not applicable" Section 4.

## Where the logic lives (for reading, not editing)

- `certifier/utils/domain_metrics.py`: the single gate (`allows("<kind>:<item>")`)
- `certifier/configs/domain_metrics.yml`: tags, selectable metrics, and what data each certificate item needs
- Per-run documents carry `metric_domain`, `selected_metrics`, `enabled_metrics`. `None` downstream means "not applicable", never 0.
