# HolmesGPT (https://github.com/HolmesGPT/holmesgpt) packaged as an ACE agent.
#
# HolmesGPT is a one-shot CLI (`holmes ask "<question>"`). run.sh turns it into
# the long-running agent ACE expects: it reads ACE's agent env contract
# (OPENAI_BASE_URL, MODEL_ALIAS, AGENT_SCOPE_NAMESPACE, SCAN_INTERVAL, ...) and
# asks the same investigation question every SCAN_INTERVAL seconds until the
# experiment ends. Upstream HolmesGPT itself is installed unmodified.
#
# Base images: upstream names by default (plain `docker build` works anywhere).
# scripts/build-and-push.sh, setup.sh and prepare-images.sh pass the copy from
# IMAGE_REGISTRY / the frozen agentcert/ Docker Hub copies (scripts/lib/registry.sh).
ARG PYTHON_IMAGE=python:3.12-slim
FROM ${PYTHON_IMAGE}

ARG HOLMESGPT_VERSION=0.47.0
ARG KUBECTL_VERSION=v1.31.4

ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

# kubectl: HolmesGPT's kubernetes/* toolsets shell out to it and authenticate
# with the pod's ServiceAccount (in-cluster config), not through ACE's MCP.
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
    && arch="$(dpkg --print-architecture)" \
    && curl -fsSLo /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${arch}/kubectl" \
    && chmod +x /usr/local/bin/kubectl \
    && rm -rf /var/lib/apt/lists/*

RUN pip install "holmesgpt==${HOLMESGPT_VERSION}"

RUN useradd --create-home --uid 10001 holmes
COPY --chmod=0755 run.sh /usr/local/bin/ace-holmes-run
COPY --chmod=0755 notify.py /usr/local/bin/ace-holmes-notify
USER holmes
WORKDIR /home/holmes

ENTRYPOINT ["/usr/local/bin/ace-holmes-run"]
