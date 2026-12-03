---
title: "Setup"
nav_order: 2
has_children: true
nav_fold: true
---

# Set up ACE

One command starts the entire platform: a Kubernetes cluster, MongoDB, the AgentCert
control plane (auth + GraphQL + UI), LiteLLM, Langfuse, and the Certifier.

---

## Quick Start

> **Enterprise environment or open / local setup?** See [quickstart-registry.md](quickstart-registry.md): `IMAGE_REGISTRY` selects the registry for images that are pulled or published.

**For a kind deployment:** Docker with Compose v2, git, kind, kubectl, helm, and Python 3. Docker, Compose v2, and git are the hard checks in `scripts/check-prerequisites.sh`; the Kubernetes tools are needed for this route, and setup helpers use Python 3.

<div class="callout callout-warning">
<span class="callout-title">⚠ <code>--deploy</code> is required — plain <code>./scripts/setup.sh</code> only builds images</span>
Without <code>--deploy</code> (or <code>--restart</code>) the script builds every image and <strong>exits</strong>; it never writes <code>.env</code>, never creates a cluster and never asks a question. A build-only run ends with:
<pre><code>======================================
  All images built successfully!
======================================
  Build-only run: nothing was deployed and no cluster was changed.
  Next: ./scripts/setup.sh --deploy    (configure .env, create the cluster and install ACE)</code></pre>
That is a successful build, not a failure — but the platform is not running yet. Run <code>./scripts/setup.sh --deploy</code> to install it.
</div>

<div class="qs-steps">
  <div class="qs-step">
    <div class="qs-num">1</div>
    <div class="qs-body">
      <strong>Clone with submodules</strong>
      <pre><code>git clone --recurse-submodules https://github.com/AgentCert/ace-monorepo
cd ace-monorepo</code></pre>
    </div>
  </div>
      <p>If you cloned without <code>--recurse-submodules</code>, the setup wizard initializes the required submodules before it starts building. You can therefore continue directly to the next step.</p>
  <div class="qs-step">
    <div class="qs-num">2</div>
    <div class="qs-body">
      <strong>Run the setup wizard — configures .env, builds images, creates the kind cluster, deploys, connects chaos infrastructure</strong>
      <pre><code>./scripts/setup.sh --deploy</code></pre>
      <p>Choose an LLM provider when asked. If you leave all hosted-provider keys empty, the wizard offers Ollama and a multi-GB local model download. Review that choice before accepting the defaults. Azure OpenAI credentials are required to produce certification reports.</p>
      <ul>
        <li><strong>Build ALL locally</strong> — Enter at <code>Choice [p/l/A/n]</code> selects <em>build ALL locally</em>: every first-party image (control plane, installers, agents, sidecar, ITBench runner) and the immutable <em>hub bundle</em> (app/agent/fault catalogs + charts) is built from <em>this checkout</em> and side-loaded into kind, so what runs is exactly what you cloned. Nothing is cloned from GitHub at runtime.</li>
        <li><strong>Helm</strong> deploy — Enter at <code>Choice [k/H/n]</code> selects <code>h</code> (Helm); <code>k</code> = plain <code>kubectl apply</code> of the same stack, <code>n</code> = skip deploying.</li>
        <li>After the stack is up, setup registers the <code>ace-local</code> chaos infrastructure and waits until it is connected, then seeds the demo experiments.</li>
      </ul>
      <p>Setup stops with an explicit error if a required image fails to build or the hub bundle cannot be prepared, rather than deploying something that fails later with <code>ImagePullBackOff</code>. See <a href="{{ "/setup/managing-services.html" | relative_url }}">Managing services</a> for day-to-day commands.</p>
    </div>
  </div>
  <div class="qs-step">
    <div class="qs-num">3</div>
    <div class="qs-body">
      <strong>Confirm it finished</strong>
      <p>A successful install ends with this banner — the ports are read from your <code>.env</code>, so they may differ on a shared host:</p>
      <pre><code>=======================================================
  ✓ ACE stack deployed via Helm
=======================================================
  Release       ace  (namespace: ace)
  AgentCert UI  http://localhost:2001          login: admin / litmus
  Langfuse      http://localhost:4002          login: admin@agentcert.local / agentcert-admin
  Certifier     http://localhost:18000/docs
  LiteLLM       http://localhost:14000
  MongoDB       localhost:27017

  status:   kubectl get pods -n ace
=======================================================</code></pre>
      <p>If the banner instead carries <code>! Chaos infrastructure is NOT connected</code>, the stack is up but experiments cannot run yet — fix the warnings above it and re-run <code>./scripts/setup.sh --restart</code>.</p>
    </div>
  </div>
</div>

Open the AgentCert UI URL setup prints at the end (default **[http://localhost:2001](http://localhost:2001)** — on a shared host the port may differ; see `KIND_HOSTPORT_WEB` in `.env`) · login `admin / litmus`, then go straight to **[Run your first experiment]({{ "/setup/running-an-experiment.html" | relative_url }})**.

<div class="callout callout-info">
<span class="callout-title">First run</span>
Building every image locally and creating the kind cluster can take tens of minutes the
first time (Docker layer caches make later runs much faster). Re-apply an existing configuration
without re-entering configuration with <code>./scripts/setup.sh --restart</code>.
An interactive restart may still ask which deployment method to use.<br>
<strong>Stuck?</strong> Join <a href="https://join.slack.com/t/agentcertific-evj3152/shared_invite/zt-4066ekqer-uIT~K_URfwiC15KlwT5Pjw">Slack ↗</a> — the fastest way to get unblocked.
</div>

---

## Prerequisites

| Tool | Min version | Check | Install |
|---|---|---|---|
| Docker Engine | 28+ | `docker --version` | [docs.docker.com ↗](https://docs.docker.com/engine/install/) |
| User in `docker` group | — | `groups \| grep docker` | `sudo usermod -aG docker $USER` then re-login |
| kind | v0.20+ | `kind version` | [kind releases ↗](https://github.com/kubernetes-sigs/kind/releases) or `go install sigs.k8s.io/kind@latest` |
| kubectl | v1.27+ | `kubectl version --client` | `sudo snap install kubectl --classic` or [kubernetes.io ↗](https://kubernetes.io/docs/tasks/tools/) |
| git | any | `git --version` | `sudo apt-get install git` |
| helm | v3.12+ | `helm version --short` | [helm.sh ↗](https://helm.sh/docs/intro/install/) — used by the default (Helm) deploy |
| python3 | 3.8+ | `python3 --version` | `sudo apt-get install python3` — setup's own helpers (stdlib only). Python **3.12** is needed only to run the certifier as a host process (local dev); `check-prerequisites.sh` can install it with `uv` when `ACE_PREREQ_BOOTSTRAP_PYTHON=1`. |

Only **Docker, `docker compose` v2 and git** are hard checks in the prerequisite script — missing any of
them stops the run with `✗ docker, docker compose, and git are required for any setup
path.` kind, kubectl, helm, Node and Go are reported as warnings with the install
command, and a Docker version below 28 only warns (`Continuing anyway.`). Python 3
is used by setup helpers, though the checker only reports Python 3.12 for host-side
certifier development. A clean
check ends with `✓ All required prerequisites satisfied.`

**LLM provider for the agent** — choose one of the hosted providers below or the
Ollama option offered by the wizard when no hosted key is configured:

<div class="route-grid" style="grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); margin-top: .6rem; margin-bottom: .8rem;">
  <div class="route-card">
    <div class="route-label">Azure OpenAI</div>
    <div class="route-card-when">Powers both the <strong>flash-agent</strong> and the <strong>certifier</strong>. Required if you want certification reports.</div>
  </div>
  <div class="route-card">
    <div class="route-label">Google Gemini</div>
    <div class="route-card-when">Powers the <strong>flash-agent</strong> only. Provides <code>gemini-3-flash</code>, <code>gemini-2.5-flash</code>, <code>gemini-2.5-flash-lite</code>.</div>
  </div>
  <div class="route-card">
    <div class="route-label">OpenRouter</div>
    <div class="route-card-when">Powers the <strong>flash-agent</strong> only. Provides the <code>auto-free</code> alias for no-cost routing.</div>
  </div>
</div>

<div class="callout callout-warning">
<span class="callout-title">Certifier always needs Azure OpenAI</span>
The 4-phase certification pipeline calls Azure OpenAI directly (standard model, reasoning model, embedding model). If you skip Azure credentials the flash-agent can still run experiments via Gemini or OpenRouter, but the certifier will not produce reports.
</div>

---

## Pipeline in action

<div style="width:100%;height:480px;border-radius:12px;overflow:hidden;border:1px solid #e2e8f0;box-shadow:0 4px 24px rgba(0,0,0,.08);margin:1rem 0 1.5rem">
  <iframe
    src="../animated_archiecture/agentcert_workflow_animation.html"
    style="width:100%;height:100%;border:none"
    scrolling="no"
    title="AgentCert workflow animation — fault injection → MCP trace → certification">
  </iframe>
</div>

---

## What Comes Up

`./scripts/setup.sh --deploy` deploys the full platform into a kind cluster:

<div class="svc-grid">
  <div class="svc-card">
    <div class="svc-card-name">Web UI</div>
    <div class="svc-card-desc">AgentCert console — agents, experiments, reports</div>
    <a href="http://localhost:2001" class="svc-card-port">:2001</a>
  </div>
  <div class="svc-card">
    <div class="svc-card-name">GraphQL API</div>
    <div class="svc-card-desc">Control plane: registries, experiment logic, Helm bridge</div>
    <span class="svc-card-port">:8081</span>
  </div>
  <div class="svc-card">
    <div class="svc-card-name">Auth</div>
    <div class="svc-card-desc">JWT issuance + OIDC via Dex</div>
    <span class="svc-card-port">:3005 / :3030</span>
  </div>
  <div class="svc-card">
    <div class="svc-card-name">MongoDB</div>
    <div class="svc-card-desc">Sole persistence layer (replica set <code>rs0</code>)</div>
    <span class="svc-card-port">:27017</span>
  </div>
  <div class="svc-card">
    <div class="svc-card-name">LiteLLM</div>
    <div class="svc-card-desc">LLM gateway — proxies calls to Azure OpenAI / Gemini / OpenRouter</div>
    <a href="http://localhost:14000" class="svc-card-port">:14000</a>
  </div>
  <div class="svc-card">
    <div class="svc-card-name">Langfuse</div>
    <div class="svc-card-desc">Trace store — every agent decision recorded here</div>
    <a href="http://localhost:4002" class="svc-card-port">:4002</a>
  </div>
  <div class="svc-card">
    <div class="svc-card-name">Certifier</div>
    <div class="svc-card-desc">4-phase pipeline → 12-section certification report</div>
    <a href="http://localhost:18000/docs" class="svc-card-port">:18000/docs</a>
  </div>
</div>

All services run as Kubernetes Deployments in the `ace` namespace inside a local
kind cluster. Ports are exposed via NodePort services and kind's `extraPortMappings`
so they are reachable on `localhost` from the VM.

---

## System Architecture

ACE composes four subsystems. Understanding how they connect makes debugging and extending the platform straightforward.

<div class="arch-diagram">

  <div class="arch-box arch-box-cp">
    <div class="arch-box-title">ACE Control Plane — namespace: ace</div>
    <div class="arch-services">
      <div class="arch-svc">Web UI <span class="arch-svc-port">:2001</span></div>
      <span class="arch-arrow-h">⟷</span>
      <div class="arch-svc">GraphQL API <span class="arch-svc-port">:8081</span></div>
      <span class="arch-arrow-h">⟷</span>
      <div class="arch-svc">Auth <span class="arch-svc-port">:3005 / :3030</span></div>
    </div>
    <div class="arch-services" style="margin-top:.4rem;">
      <div class="arch-svc">MongoDB <span class="arch-svc-port">:27017</span></div>
    </div>
  </div>

  <div class="arch-connector">
    <div class="arch-connector-line"></div>
    <div class="arch-connector-label">Argo Workflow + Helm install</div>
    <div class="arch-connector-line"></div>
    <div class="arch-connector-arrow">▼</div>
  </div>

  <div class="arch-box arch-box-k8s">
    <div class="arch-box-title">Kubernetes Cluster — kind / AKS / your own</div>
    <div class="arch-services">
      <div class="arch-svc">SockShop (SUT)<span class="arch-svc-note">Prometheus · Grafana</span></div>
      <span class="arch-arrow-h">⟷</span>
      <div class="arch-svc">Flash ITOps Agent<span class="arch-svc-note">agent-sidecar · MCP servers</span></div>
      <span class="arch-arrow-h">←</span>
      <div class="arch-svc">Chaos Faults<span class="arch-svc-note">LitmusChaos operator</span></div>
    </div>
  </div>

  <div class="arch-connector">
    <div class="arch-connector-line"></div>
    <div class="arch-connector-label">LLM calls · OTEL traced</div>
    <div class="arch-connector-line"></div>
    <div class="arch-connector-arrow">▼</div>
  </div>

  <div class="arch-single">
    <div class="arch-pill arch-pill-amber">
      LiteLLM proxy
      <span class="arch-pill-port">:14000</span>
      <span class="arch-pill-note">Azure OpenAI · Gemini · OpenRouter</span>
    </div>
  </div>

  <div class="arch-connector">
    <div class="arch-connector-line"></div>
    <div class="arch-connector-label">trace spans</div>
    <div class="arch-connector-line"></div>
    <div class="arch-connector-arrow">▼</div>
  </div>

  <div class="arch-single">
    <div class="arch-pill arch-pill-blue">
      Langfuse
      <span class="arch-pill-port">:4002</span>
      <span class="arch-pill-note">trace store · every agent decision recorded</span>
    </div>
  </div>

  <div class="arch-connector">
    <div class="arch-connector-line"></div>
    <div class="arch-connector-arrow">▼</div>
  </div>

  <div class="arch-box arch-box-cert">
    <div class="arch-box-title">Certifier — 4-phase pipeline · :18000</div>
    <div class="arch-phases">
      <div class="arch-phase">
        <span class="arch-phase-num">Phase 0 · </span>Fault Bucketing
        <span class="arch-phase-desc">LLM classifies trace events into per-fault windows</span>
      </div>
      <div class="arch-phase">
        <span class="arch-phase-num">Phase 1 · </span>Metrics Extraction
        <span class="arch-phase-desc">TTD · TTR · hallucination score · PII rate  ×30 runs</span>
      </div>
      <div class="arch-phase">
        <span class="arch-phase-num">Phase 2 · </span>Statistical Aggregation
        <span class="arch-phase-desc">mean · P95 · confidence intervals across all runs</span>
      </div>
      <div class="arch-phase">
        <span class="arch-phase-num">Phase 3 · </span>Certification
        <span class="arch-phase-desc">12-section report · pass/fail verdict → PDF</span>
      </div>
    </div>
  </div>

</div>

**One experiment run, step by step:**

1. A fault is selected from the Fault Library (application / network / resource)
2. LitmusChaos injects it into SockShop on Kubernetes
3. Flash agent investigates via MCP tools — every call traced through OTEL → LiteLLM → Langfuse
4. Certifier reads the trace, buckets it, extracts metrics, stores them in MongoDB
5. After 30 runs: aggregation → hypothesis testing → 12-section report → PDF

---

## Choose Your Route

<div class="route-grid">
  <div class="route-card">
    <div class="route-label">Route 1</div>
    <div class="route-card-title">Existing local cluster</div>
    <div class="route-card-env">CLUSTER_MODE=local</div>
    <div class="route-card-when">You already have a kind / minikube / k3s cluster and <code>kubectl</code> points at it. The full ACE stack is deployed into that cluster.</div>
    <a href="{{ "/setup/route-1-existing-cluster.html" | relative_url }}" class="route-card-link">Setup guide →</a>
  </div>
  <div class="route-card">
    <div class="route-label">Route 2</div>
    <div class="route-card-title">Fresh VM (kind)</div>
    <div class="route-card-env">CLUSTER_MODE=fresh</div>
    <div class="route-card-when">Clean VM with Docker + kind + kubectl but no cluster yet. The wizard creates a kind cluster with the right port mappings. Services are on <code>localhost</code> immediately.</div>
    <a href="{{ "/setup/route-2-fresh-kind.html" | relative_url }}" class="route-card-link">Setup guide →</a>
  </div>
  <div class="route-card">
    <div class="route-label">Route 3</div>
    <div class="route-card-title">Cloud cluster (AKS / EKS / GKE)</div>
    <div class="route-card-env">CLUSTER_MODE=local</div>
    <div class="route-card-when">VM is already logged in to a cloud cluster (<code>az aks get-credentials</code> etc.) and <code>kubectl get nodes</code> works. ACE deploys into the cloud cluster; browser UIs exposed via LoadBalancer.</div>
    <a href="{{ "/setup/route-3-cloud-aks.html" | relative_url }}" class="route-card-link">Setup guide →</a>
  </div>
  <div class="route-card">
    <div class="route-label">Local Dev</div>
    <div class="route-card-title">Host processes</div>
    <div class="route-card-env">scripts/azure_build/start-agentcert-v2.sh</div>
    <div class="route-card-when">Actively developing the Go backend or React frontend. Auth, GraphQL, and the UI run directly on the host with hot-reload; MongoDB, Langfuse, LiteLLM, and the Certifier run in Docker.</div>
    <a href="{{ "/setup/local-dev.html" | relative_url }}" class="route-card-link">Setup guide →</a>
  </div>
</div>

---

## After the Stack Is Up

Follow the experiment guide to run your first certification:

- **[Run your first experiment →]({{ "/setup/running-an-experiment.html" | relative_url }})** — UI walkthrough from login to report
- **[Managing & restarting services →]({{ "/setup/managing-services.html" | relative_url }})** — day-to-day kubectl commands

### Useful commands

```bash
kubectl get pods -n ace                                    # health check
kubectl logs -n ace deploy/graphql -f                      # control plane logs
kubectl logs -n ace deploy/certifier -f                    # pipeline logs
kubectl rollout restart -n ace deploy/auth deploy/graphql deploy/web deploy/certifier  # reload config
./scripts/shut_down.sh                                     # tear down this checkout (dumps MongoDB first)
```

The cluster is named `agentcert-<ACE_INSTANCE_NAME>`, not `agentcert` — use
`./scripts/shut_down.sh` rather than a hand-written `kind delete cluster`, so the
MongoDB dump and the ownership marker are handled for you.

<div class="callout callout-warning">
<span class="callout-title">⚠ Applying .env changes</span>
After editing <code>.env</code>, re-run <code>./scripts/setup.sh --restart</code> to reuse saved configuration, or <code>./scripts/setup.sh --deploy</code> to change it. On an interactive run, choose <code>h</code> or <code>k</code> if the deployment-method prompt appears. Setup recreates the <code>ace-env</code> Secret and rolls out affected deployments.
</div>

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Pods stuck in `Pending` | `kubectl describe pod -n ace <pod>` — usually a PVC or image pull issue |
| UI at :2001 shows blank | GraphQL not ready — `kubectl logs -n ace deploy/graphql` |
| Langfuse key errors | Delete and recreate the langfuse-web pod: `kubectl rollout restart -n ace deploy/langfuse-web` |
| LiteLLM 401 errors | Check the configured provider key (for Azure: `AZURE_OPENAI_KEY`) in `.env`, then run `./scripts/setup.sh --restart` |
| `kind` cluster missing port mappings | Run `./scripts/setup.sh --deploy` — it detects missing port bindings and offers to recreate the cluster |

Still stuck? **[Join Slack ↗](https://join.slack.com/t/agentcertific-evj3152/shared_invite/zt-4066ekqer-uIT~K_URfwiC15KlwT5Pjw)** or [open a GitHub issue ↗](https://github.com/AgentCert/ace-monorepo/issues).
