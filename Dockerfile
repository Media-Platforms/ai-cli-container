# Stage 1: Install AWS CLI v2 (keeps unzip out of the final image)
FROM debian:bookworm-slim AS aws-builder
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl unzip \
  && set -eux \
  && case "$TARGETARCH" in \
       amd64) AWS_ARCH="x86_64" ;; \
       arm64) AWS_ARCH="aarch64" ;; \
       *) echo "Unsupported arch: $TARGETARCH" && exit 1 ;; \
     esac \
  && curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-${AWS_ARCH}.zip" \
       -o /tmp/awscliv2.zip \
  && cd /tmp && unzip -q awscliv2.zip \
  && /tmp/aws/install -i /usr/local/aws-cli -b /usr/local/bin

# Stage 2: Runtime image
FROM node:bookworm-slim

ARG TARGETARCH
ENV DEBIAN_FRONTEND=noninteractive \
    PATH="/home/dev/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    PIP_BREAK_SYSTEM_PACKAGES=1

# Install runtime packages, Docker CLI, and GitHub CLI, then remove build-only deps
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg lsb-release less make sudo git \
      python3 python3-pip python3-venv bubblewrap ripgrep \
  && mkdir -p /etc/apt/keyrings \
  && curl -fsSL https://download.docker.com/linux/debian/gpg \
       | gpg --dearmor -o /etc/apt/keyrings/docker.gpg \
  && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
      https://download.docker.com/linux/debian $(lsb_release -cs) stable" \
      > /etc/apt/sources.list.d/docker.list \
  && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
       | gpg --dearmor -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
  && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] \
      https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
  && apt-get update && apt-get install -y --no-install-recommends \
      docker-ce-cli docker-compose-plugin gh \
  && apt-get purge -y --auto-remove gnupg lsb-release \
  && rm -rf /var/lib/apt/lists/*

# Non-root user.  "dev" is deliberately given no sudo rights
# and is not in the sudo group: with them, a process in the
# container could run "docker -H unix:///var/run/docker-real.sock"
# as root and bypass the socket proxy entirely.  sudo is still
# installed because root uses it to drop privileges to dev,
# both in the build steps below and in start-ai-cli.
RUN useradd -ms /bin/bash dev && \
  mkdir -p /home/dev/.codex /home/dev/.config/gcloud /home/dev/.gemini /home/dev/.pi /home/dev/.local/bin && \
  chown -R dev:dev /home/dev/.codex /home/dev/.config /home/dev/.gemini /home/dev/.pi /home/dev/.local

# Copy AWS CLI from builder stage
COPY --from=aws-builder /usr/local/aws-cli /usr/local/aws-cli
COPY --from=aws-builder /usr/local/bin/aws /usr/local/bin/aws
COPY --from=aws-builder /usr/local/bin/aws_completer /usr/local/bin/aws_completer

# Install Claude Code
RUN sudo --preserve-env=PATH -u dev -H env HOME=/home/dev \
      bash -lc 'curl -fsSL https://claude.ai/install.sh | bash'

# Install OpenAI Codex CLI
RUN npm install -g @openai/codex

# Install Google Gemini CLI
RUN npm install -g @google/gemini-cli@latest

# Install the Pi coding agent.  Its install instructions skip package
# install scripts, which it does not need.
RUN npm install -g --ignore-scripts @earendil-works/pi-coding-agent@latest

# Install MCP Python package for pdb_mcp_server (separate layer for caching)
RUN sudo --preserve-env=PATH,PIP_BREAK_SYSTEM_PACKAGES -u dev -H env HOME=/home/dev \
      python3 -m pip install --user --no-cache-dir mcp
USER dev
WORKDIR /work

# Copy container plugin (subagents, MCP servers, and config)
COPY --chown=dev:dev container-plugin /home/dev/container-plugin

USER root
WORKDIR /work

# Docker socket proxy: filter privileged containers and restrict mounts
COPY docker-socket-proxy/docker_socket_proxy.py /usr/local/bin/docker-socket-proxy
RUN chmod +x /usr/local/bin/docker-socket-proxy

# Entrypoint script: launch proxy, drop root privs
COPY start-ai-cli /usr/local/bin/start-ai-cli
RUN chmod +x /usr/local/bin/start-ai-cli

ENTRYPOINT ["/usr/local/bin/start-ai-cli"]
