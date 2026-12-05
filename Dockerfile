FROM node:24-bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

# Install base tools, Python, C/C++ toolchain, ripgrep, and GitHub CLI
RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    openssh-client \
    python3 \
    python3-dev \
    python3-pip \
    python3-venv \
    bash \
    curl \
    jq \
    openssl \
    ripgrep \
    build-essential \
    ca-certificates \
    gnupg && \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /usr/share/keyrings/githubcli-archive-keyring.gpg && \
    chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list && \
    apt-get update && apt-get install -y --no-install-recommends gh && \
    rm -rf /var/lib/apt/lists/*

# Install latest Go and uv/uvx from official multi-arch images
COPY --from=golang:bookworm /usr/local/go /usr/local/go
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/

# Install coding agent CLIs symmetrically (place omp under /opt/omp with manager.json so `omp update` points to `ocd --rebuild`)
RUN npm install -g opencode-ai @anthropic-ai/claude-code && npm cache clean --force && \
    mkdir -p /opt/omp/bin && \
    curl -fsSL https://omp.sh/install | PI_INSTALL_DIR=/opt/omp/bin sh && \
    printf '{"manager":"ocd","name":"ocd --rebuild"}\n' > /opt/omp/manager.json && \
    ln -sf /opt/omp/bin/omp /usr/local/bin/omp

ARG USER_UID=1000
ARG USER_GID=1000

# Create non-root agent user matching build-time UID/GID
RUN userdel -r node 2>/dev/null || true && \
    groupdel node 2>/dev/null || true && \
    if ! getent group ${USER_GID} >/dev/null; then groupadd -g ${USER_GID} agent; fi && \
    GROUP_NAME=$(getent group ${USER_GID} | cut -d: -f1) && \
    if ! getent passwd ${USER_UID} >/dev/null; then \
        useradd -u ${USER_UID} -g "$GROUP_NAME" -s /bin/bash -m -d /home/agent agent; \
    else \
        EXISTING_USER=$(getent passwd ${USER_UID} | cut -d: -f1) && \
        usermod -l agent -d /home/agent -m "$EXISTING_USER" 2>/dev/null || true; \
    fi && \
    mkdir -p /home/agent/.config /home/agent/.claude /home/agent/.omp/agent /home/agent/.omp/plugins/cache /home/agent/.omp-natives /home/agent/.local/state /home/agent/.local/share /home/agent/.cache /home/agent/go /workspace && \
    chown -R ${USER_UID}:${USER_GID} /home/agent /workspace

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

USER agent

ENV HOME="/home/agent"
ENV GOPATH="/home/agent/go"
ENV PATH="/home/agent/go/bin:/usr/local/go/bin:${PATH}"
ENV DISABLE_AUTOUPDATER=1
ENV OMP_DAEMON_DIR="/tmp/omp-daemon"

WORKDIR /workspace

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
