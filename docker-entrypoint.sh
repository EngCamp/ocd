#!/usr/bin/env bash
set -e

# Docker --env-file preserves surrounding quotes literally; strip matching outer quotes
while IFS= read -r _env_name; do
    [[ "$_env_name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    _env_val="${!_env_name}"
    if [ ${#_env_val} -ge 2 ]; then
        case "$_env_val" in
            \"*\") export "$_env_name=${_env_val:1:${#_env_val}-2}" 2>/dev/null || true ;;
            \'*\') export "$_env_name=${_env_val:1:${#_env_val}-2}" 2>/dev/null || true ;;
        esac
    fi
done < <(compgen -e)
unset _env_name _env_val

# In --direct mode, strip gateway proxy URLs and virtual keys; otherwise propagate BIFROST_API_KEY
if [ "${OCD_DIRECT:-0}" = "1" ]; then
    unset OPENAI_API_BASE OPENAI_BASE_URL ANTHROPIC_BASE_URL BIFROST_API_KEY BIFROST_BASE_URL BIFROST_MCP_API_KEY
    case "${OPENAI_API_KEY:-}" in sk-bf-*|bf_*|dummy*) unset OPENAI_API_KEY ;; esac
    case "${ANTHROPIC_API_KEY:-}" in sk-bf-*|bf_*|dummy*) unset ANTHROPIC_API_KEY ;; esac
    case "${ANTHROPIC_AUTH_TOKEN:-}" in sk-bf-*|bf_*|dummy*) unset ANTHROPIC_AUTH_TOKEN ;; esac
elif [ -n "${BIFROST_API_KEY:-}" ]; then
    export BIFROST_MCP_API_KEY="${BIFROST_MCP_API_KEY:-$BIFROST_API_KEY}"
    export BIFROST_BASE_URL="${BIFROST_BASE_URL:-${OPENAI_API_BASE:-http://host.docker.internal:${BIFROST_PORT:-8321}/v1}}"
    if [ "${OCD_AGENT:-}" != "omp" ] && { [ -n "${OPENAI_API_BASE:-}" ] || [ -n "${OPENAI_BASE_URL:-}" ]; }; then
        export OPENAI_API_KEY="${OPENAI_API_KEY:-$BIFROST_API_KEY}"
    fi
    if [ "${OCD_AGENT:-}" != "omp" ] && [ -n "${ANTHROPIC_BASE_URL:-}" ]; then
        export ANTHROPIC_AUTH_TOKEN="${ANTHROPIC_AUTH_TOKEN:-$BIFROST_API_KEY}"
    fi
fi

# Keep OMP daemon sockets and locks on container-local /tmp rather than host bind mounts
export OMP_DAEMON_DIR="${OMP_DAEMON_DIR:-/tmp/omp-daemon}"

# Bridge OLLAMA_API_BASE (OpenCode) to OLLAMA_BASE_URL (OMP) when unset
if [ -n "${OLLAMA_API_BASE:-}" ] && [ -z "${OLLAMA_BASE_URL:-}" ]; then
    export OLLAMA_BASE_URL="$OLLAMA_API_BASE"
fi

TOKEN_FILE="/run/secrets/github_token"

get_current_token() {
    if [ -f "$TOKEN_FILE" ]; then
        cat "$TOKEN_FILE"
    elif [ -n "$GITHUB_TOKEN" ]; then
        echo "$GITHUB_TOKEN"
    fi
}

apply_token() {
    local token
    token=$(get_current_token)

    if [ -z "$token" ] || [ "$token" = "null" ]; then
        return 0
    fi

    # 1. Update Git credential store
    echo "https://x-access-token:${token}@github.com" > "${HOME}/.git-credentials"
    chmod 600 "${HOME}/.git-credentials"

    # 2. Update GitHub CLI (gh) configuration
    mkdir -p "${HOME}/.config/gh"
    cat << YAML > "${HOME}/.config/gh/hosts.yml"
github.com:
    oauth_token: ${token}
    user: ${GIT_AUTHOR_NAME:-agent-bot}
    git_protocol: https
YAML
}

# 1. Configure Git globals
git config --global --add safe.directory "*"
git config --global credential.helper "store --file ${HOME}/.git-credentials"
git config --global url."https://github.com/".insteadOf "git@github.com:"
git config --global --add url."https://github.com/".insteadOf "ssh://git@github.com/"

if [ -n "$GIT_AUTHOR_NAME" ]; then
    git config --global user.name "$GIT_AUTHOR_NAME"
fi
if [ -n "$GIT_AUTHOR_EMAIL" ]; then
    git config --global user.email "$GIT_AUTHOR_EMAIL"
fi

# 2. Apply initial token
apply_token

# 3. If a token file is mounted, watch for updates from host in background
if [ -f "$TOKEN_FILE" ]; then
    (
        last_token="$(get_current_token)"
        while true; do
            sleep 10
            curr_token="$(get_current_token)"
            if [ -n "$curr_token" ] && [ "$curr_token" != "$last_token" ]; then
                apply_token
                last_token="$curr_token"
            fi
        done
    ) &
fi

# 4. Hand over execution:
# - If no arguments or flags (-*, --*), launch selected agent (default: opencode)
# - If explicit agent or command in PATH (e.g. claude, omp, bash, git, gh), execute directly
# - Otherwise, pass arguments through to selected agent
DEFAULT_AGENT="${OCD_AGENT:-opencode}"

if [ $# -eq 0 ] || [ "${1#-}" != "$1" ]; then
    exec "$DEFAULT_AGENT" "$@"
elif [ "$1" = "opencode" ] || [ "$1" = "claude" ] || [ "$1" = "omp" ]; then
    exec "$@"
elif command -v "$1" >/dev/null 2>&1; then
    exec "$@"
else
    exec "$DEFAULT_AGENT" "$@"
fi
