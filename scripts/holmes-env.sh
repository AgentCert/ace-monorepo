# Source this to point the HolmesGPT CLI at ACE's LiteLLM:
#
#   source scripts/holmes-env.sh            # default model gpt-4o
#   source scripts/holmes-env.sh claude-haiku-5-5
#   ask "Investigate the sock-shop namespace and give the root cause of any problem."
#
# Sets MODEL (HolmesGPT's default model; unset it falls back to gpt-5.4, which
# LiteLLM rejects with "Invalid model name"), the LiteLLM URL and key, the tool
# memory limit, and an `ask` command that is read-only (--bash-always-deny)
# and never waits for keyboard input (< /dev/null).

_ace_root="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
_ace_env() { grep -m1 "^$1=" "${_ace_root}/.env" 2>/dev/null | cut -d= -f2-; }

if [[ -f "${HOME}/.venvs/holmes/bin/activate" ]]; then
  source "${HOME}/.venvs/holmes/bin/activate"
else
  echo "HolmesGPT venv not found: python3.12 -m venv ~/.venvs/holmes && ~/.venvs/holmes/bin/pip install holmesgpt==0.47.0" >&2
fi

_port="$(_ace_env KIND_HOSTPORT_LITELLM)"; _port="${_port:-$(_ace_env LITELLM_PORT)}"
_holmes_litellm_port="${_port:-14000}"
_holmes_proxy="${_ace_root}/agent-sidecar/proxy.py"
export OPENAI_API_BASE="http://localhost:${_holmes_litellm_port}/v1"
export OPENAI_API_KEY="$(_ace_env LITELLM_MASTER_KEY)"
export MODEL="openai/${1:-gpt-4o}"
export TOOL_MEMORY_LIMIT_MB=4096

ask() {
  local proxy_pid="" proxy_port="" trace_id=""
  if [[ "${HOLMES_SINGLE_TRACE:-1}" != "0" && -f "${_holmes_proxy}" ]]; then
    proxy_port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
    trace_id="${NOTIFY_ID:-cli-holmes-$(date -u +%Y%m%dT%H%M%SZ)-$$}"
    NOTIFY_ID="${trace_id}" \
      AGENT_NAME="${AGENT_NAME:-holmesgpt-cli}" \
      UPSTREAM_URL="http://127.0.0.1:${_holmes_litellm_port}" \
      SIDECAR_PORT="${proxy_port}" \
      CONFIG_MOUNT="/nonexistent" \
      python3 "${_holmes_proxy}" >/dev/null 2>&1 &
    proxy_pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      python3 -c "import socket; s=socket.create_connection(('127.0.0.1', ${proxy_port}), 0.2); s.close()" 2>/dev/null && break
      sleep 0.2
    done
    echo "[holmes-env] Langfuse trace_id=${trace_id}" >&2
    OPENAI_API_BASE="http://127.0.0.1:${proxy_port}/v1" \
      holmes ask "$*" --no-interactive --bash-always-deny < /dev/null
    local rc=$?
    kill "${proxy_pid}" 2>/dev/null || true
    wait "${proxy_pid}" 2>/dev/null || true
    return "${rc}"
  fi
  holmes ask "$*" --no-interactive --bash-always-deny < /dev/null
}

echo "HolmesGPT -> ${OPENAI_API_BASE}  model ${MODEL}  (read-only, single-trace via agent-sidecar). Usage: ask \"<question>\""
unset _port _ace_root
unset -f _ace_env
