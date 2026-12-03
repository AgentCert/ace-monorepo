---
title: "Open-Source SRE Agents & Benchmarks"
parent: "Reference"
nav_order: 7
---

# Open-Source SRE Agents & Benchmarks

A short survey of open-source AI agents for Site Reliability Engineering (SRE), the public
benchmarks that evaluate them, and how ACE compares agent iterations. Checked on 2026-11-23;
published numbers are quoted from their source, not reproduced.

## 1. Open-source SRE agents

| Agent | What it does | Official docs | Source | License |
|---|---|---|---|---|
| **HolmesGPT** (CNCF Sandbox) | Investigates an alert: an LLM loop runs read-only tools (kubectl, logs, Prometheus, Grafana) until it names a root cause | [holmesgpt.dev](https://holmesgpt.dev) · [CNCF](https://www.cncf.io/projects/holmesgpt/) | [GitHub](https://github.com/HolmesGPT/holmesgpt) | Apache-2.0 |
| **K8sGPT** (CNCF Sandbox) | Scans a cluster with fixed analyzers; an LLM explains each finding. A scanner, not an investigator | [docs.k8sgpt.ai](https://docs.k8sgpt.ai) · [CNCF](https://www.cncf.io/projects/k8sgpt/) | [GitHub](https://github.com/k8sgpt-ai/k8sgpt) | Apache-2.0 |
| **kagent** (CNCF Sandbox) | Kubernetes-native agent framework: agents are custom resources with MCP tools for Kubernetes, Helm, Argo, Prometheus | [kagent.dev/docs](https://kagent.dev/docs) · [CNCF](https://www.cncf.io/projects/kagent/) | [GitHub](https://github.com/kagent-dev/kagent) | Apache-2.0 |
| **Aurora** | LangGraph agents investigate incidents across AWS, Azure, GCP and Kubernetes | [aurorasre.ai](https://www.aurorasre.ai) | [GitHub](https://github.com/Arvo-AI/aurora) | Apache-2.0 |
| **OpenSRE** (Tracer) | Agent for CI/CD and reliability incidents | — | [GitHub](https://github.com/Tracer-Cloud/opensre) | Apache-2.0 |
| **ITBench SRE agent** (IBM Research) | Reference SRE, CISO and FinOps agents for the ITBench benchmark | [ITBench paper](https://arxiv.org/abs/2502.05352) | [GitHub](https://github.com/itbench-hub/ITBench-CISO-SRE-FinOps-Agent) | not stated |
| **STRATUS** | Multi-agent system for detection, diagnosis and mitigation with undo-and-retry for safe actions | [Paper](https://arxiv.org/abs/2506.02009) | no public code | — |
| **Flash Agent** (ACE) | ReAct + MCP agent with hindsight reflection between scans | — | in ACE | — |
| **CrewAI SRE agent** (ACE) | Single CrewAI agent following an 8-step Kubernetes investigation protocol over MCP | — | in ACE | — |

## 2. Benchmarks and published results

| Benchmark | What it measures | Published result | References |
|---|---|---|---|
| **ITBench** (IBM Research) | SRE, CISO and FinOps incidents in live environments | IBM's SRE agent on GPT-4o resolved 24.8% of incidents (162 trials) | [Paper](https://arxiv.org/abs/2502.05352) · [Leaderboard](https://github.com/itbench-hub/ITBench/blob/main/LEADERBOARD_SRE.md) · [GitHub](https://github.com/itbench-hub/ITBench) |
| **SREGym** | 90 live SRE problems with noise, metastable and correlated failures | Diagnosis 38.1–72.6%, mitigation 40.4–78.5% across agent/model pairs (3 runs per problem) | [Paper](https://arxiv.org/abs/2605.07161) · [Leaderboard](https://sregym.com/leaderboard) · [GitHub](https://github.com/SREGym/SREGym) |
| **HolmesGPT vs K8sGPT** (vendor lab) | 19 Kubernetes faults, 38 runs | HolmesGPT found the root cause in 31/38; K8sGPT missed the problem in 12/38 | [Write-up](https://www.aurorasre.ai/blog/holmesgpt-vs-k8sgpt) |

## 3. How we compare each iteration

Every iteration is compared **with the original base harness** and **with the previous iteration**,
on the same faults, application, model and judge.

| Compare | Shows | Test (run *k* paired with run *k*) |
|---|---|---|
| Iteration N vs base | Total gain so far | McNemar's exact test (detected / mitigated); paired bootstrap CI (TTD, TTR, tokens) |
| Iteration N vs N-1 | Effect of this change | Same tests, run-wise against the previous iteration |

- An iteration is better when p < 0.05 and the confidence interval excludes zero, with Holm correction across metrics.
- Use N = 30 runs per fault; with 3–5 runs differences are rarely significant.
