# Architecture

## High-Level Model

There are three execution layers:

1. Host machine
2. Development container
3. Child containers optionally started from inside the development container

The host launcher is responsible for creating layer 2. The Docker socket proxy
exists to constrain layer 3.

## Startup Flow

### 1. Host-side launcher

The host launcher (`ai-cli-container`, installed as `claude-container`) runs on
the host and performs these steps:

1. Detect which tool flavor is requested from `basename "$0"`.
2. Fail early if Docker is unavailable or the image is missing.
3. Source `AI_CLI_GITHUB_TOKEN` from the environment or macOS Keychain when
   available so `gh` can authenticate inside the container.
4. For Codex, source `OPENAI_API_KEY` from the environment or macOS Keychain if
   the command being launched is the Codex CLI itself.
5. For Claude, select a backend (`AI_CLI_BACKEND`: `bedrock`, `gateway`, or
   `anthropic`, inferred from the environment when unset) and resolve the
   gateway key from the environment or macOS Keychain. For Gemini, only an
   explicit `AI_CLI_BACKEND=gateway` selects the gateway; it resolves the
   same key with `resolve_gateway_key` and passes it as `GEMINI_API_KEY`.
   Both take the gateway URL from `AI_CLI_GATEWAY_URL` unless the tool's own
   base URL variable is set on the host. Pi follows Gemini's rules and
   receives the URL and key as `AI_CLI_GATEWAY_URL` and
   `AI_CLI_GATEWAY_API_KEY` for its gateway extension.
6. Build a set of bind mounts based on the current directory and which optional
   host config paths exist.
7. If the current directory is a Docker Compose project, derive service names
   from `docker compose config --services` and map each `<service>.docker` name
   to Docker's `host-gateway` so the dev container can reach host-published
   ports for that project without exposing a general host alias.
8. Export the secret variables and pass them to `docker run` as `-e NAME` with
   no value, so the values are copied from the launcher's environment instead of
   appearing as command-line arguments in the host process list. Only exported
   variables can be passed this way, which is why the Keychain lookups above are
   followed by an `export`. Non-secret variables are still passed as
   `-e NAME=value`.
9. Run `docker run --rm -it ...` using the current directory as both the
   working directory and the primary writable bind mount.

### 2. Container entrypoint

The image entrypoint is `start-ai-cli`. It starts as root and:

1. Defines a PATH that preserves `/home/dev/.local/bin` when using `sudo`.
2. Checks whether `/var/run/docker-real.sock` exists.
3. If present, locks down that real socket to mode `700`.
4. Starts `docker-socket-proxy` in the background so unprivileged tooling can
   access Docker via the filtered socket at `/var/run/docker.sock`.
   If the launcher set `AI_CLI_GEMINI_SETTINGS`, it also writes that JSON to
   `/etc/gemini-cli/settings.json`, for any command. Gemini CLI reads that file
   as system settings, which override the mounted `~/.gemini/settings.json`,
   and ignores it unless root owns it and its directories. That is why the
   file is written by the root entrypoint rather than mounted from the host.
5. If the first CLI arg is a non-flag token, treats the command as an arbitrary
   process to exec as the `dev` user. For a `pi` command that starts an agent
   session (no further arguments, or a flag next), it first inserts
   `--append-system-prompt` with `container-plugin/pi-memory-bank-instruction.md`,
   because Pi has no subagents to run `memory-bank-analyzer`. When
   `AI_CLI_GATEWAY_URL` and `AI_CLI_GATEWAY_API_KEY` are set, it also adds
   `-e container-plugin/pi-extensions/ai-cli-gateway.ts`. Pi subcommands
   such as `pi install` are left unchanged.
6. Otherwise, launches `claude` as `dev` with `--plugin-dir
   /home/dev/container-plugin` and `--dangerously-skip-permissions`, plus
   `--settings "$AI_CLI_CLAUDE_SETTINGS"` when the launcher chose settings that
   must override the mounted `~/.claude/settings.json`.

The distinction in step 5 is important. The entrypoint only wraps Claude when
the command begins with flags or is empty. Commands like `bash`, `aws`, or
`codex` bypass Claude-specific argument injection.

### 3. Optional nested Docker usage

Tools running inside the development container may invoke `docker` or `docker
compose`. Those requests go to the local proxy socket, which validates container
creation requests before forwarding them to the host daemon.

## Component Interaction

### `Dockerfile`

Builds a `node:bookworm-slim`-based runtime image with:

- AWS CLI copied from a separate builder stage
- Docker CLI and Compose plugin
- GitHub CLI
- Python 3 plus `mcp`
- Claude Code installed for the `dev` user
- Codex CLI installed globally with npm
- Gemini CLI installed globally with npm
- bundled plugin assets copied to `/home/dev/container-plugin`

The image switches between `root` and `dev` during build so install steps happen
under the right user context.

### `ai-cli-container` (installed as `claude-container`)

Owns host concerns:

- launcher UX
- runtime environment pass-through
- host config mounting
- current directory and parent-directory access policy
- flavor-specific setup for Claude/Codex/Gemini/Pi

### `start-ai-cli`

Owns in-container concerns:

- protecting the real Docker socket from the unprivileged user
- starting the proxy
- dropping privileges to `dev`
- deciding whether to run Claude or an arbitrary command

### `docker-socket-proxy/docker_socket_proxy.py`

Owns Docker API filtering. It behaves as a Unix-socket HTTP proxy that answers
only requests it recognizes: anything not matched by its endpoint list is
rejected with 403, so adding a capability to the container means adding a rule,
never removing one. It rejects:

- endpoints outside the allowlist, including plugins, swarm services, configs,
  secrets, and the BuildKit `/session` and `/grpc` endpoints
- privileged containers and privileged `exec`
- capabilities outside Docker's default set (an allowlist, normalized by
  upper-casing and stripping a `CAP_` prefix, applied to both `CapAdd` and
  `Capabilities`)
- host and `container:` values for the PID, network, IPC, UTS, user and cgroup
  namespace modes
- `VolumesFrom`, `Devices`, `DeviceRequests`, `Runtime`, and an empty
  `MaskedPaths` or `ReadonlyPaths`
- `SecurityOpt` other than `no-new-privileges`, `seccomp` and `label` (not
  `label=disable`)
- log drivers other than `json-file`, `local`, `journald` and `none`
- volume drivers other than `local`, and local driver options that describe a
  bind (`type`/`o=bind`/`device`), both on `POST /volumes/create` and inside a
  `Type=volume` mount's `VolumeOptions.DriverConfig.Options`
- `POST /build` with BuildKit, `securityopt`, or a host network mode
- any `HostConfig` field it does not classify, unless the value is empty
- bind mounts outside `ALLOWED_MOUNT_BASE`
- writable bind mounts outside `ALLOWED_RW_BASE`
- requests framed with both `Content-Length` and `Transfer-Encoding`, or with
  either header repeated

It supports both `Binds` and `Mounts` forms inside Docker create payloads.

It parses requests the way the daemon does, and that correspondence is the
reason the checks hold: paths are percent-decoded, the API version prefix is
stripped so `/containers/create` and `/v1.52/containers/create` take the same
path through the code, JSON field names are matched case-insensitively because
Go's decoder does, and a body that spells one field twice is rejected instead of
guessed at.

Residual gaps are listed in the README's "What the Proxy Does Not Protect
Against" section; the main ones are unresolved symlinks in mount paths and
access to containers that already exist on the host.

### `container-plugin/`

Owns Claude-specific extras shipped in the image:

- subagent prompt definitions under `container-plugin/agents/`
- `pdb_mcp_server.py`, a stdio MCP server for interactive Pdb sessions launched
  with `docker compose run`

The top-level agent workflow checks for `memory_bank/` and `memory-bank/`
before invoking the `memory-bank-analyzer` subagent, and tells the subagent
which of them exist. The subagent itself assumes at least one is present and
only reads files in those directories, which keeps the ownership split clear:
callers decide whether to invoke it; the analyzer summarizes the contents.

## Seccomp Policy

The container runs with `--security-opt seccomp=unconfined`.  Codex's Rust
sandbox uses bubblewrap, which calls `unshare(CLONE_NEWUSER)` to create
user namespaces.  Docker's default seccomp profile blocks this syscall, so
Codex subagents silently fail to execute any tool calls without this
override.  The Docker socket proxy still enforces container-creation
policy, and the `dev` user has no direct access to the host Docker socket,
so disabling seccomp does not weaken the primary security boundary.

## Security and Trust Boundaries

### Boundary 1: Host to development container

The launcher mounts selected host files into the container. This is already a
high-trust boundary. Changes to mount lists or environment pass-through should
be treated as security-sensitive because they alter what secrets and host state
the in-container tool can access.

### Boundary 2: Development container to host Docker daemon

This is the most sensitive boundary in the repo. The proxy exists to reduce the
blast radius of allowing an AI tool to use Docker. Changes here require a clear
threat-model justification and tests.

### Boundary 3: Root to `dev` inside the container

The entrypoint starts as root only long enough to secure the real socket and
start the proxy. Normal tool execution happens as `dev`. Any change that causes
more work to happen as root should be scrutinized.

`dev` has no sudo rights and is not in the sudo group, and restoring them would
undo the whole proxy: with sudo, anything in the container can read
`/var/run/docker-real.sock` directly and ask the host daemon for a privileged
container. `sudo` stays installed only because root uses it to drop privileges
to `dev`, both in the image build and in the entrypoint. The cost is that
`apt install` and `npm install -g` no longer work at runtime, so packages belong
in the `Dockerfile`.

## Architectural Constraints

- The launcher assumes Docker is available on the host and that the built image
  tag is `ai-cli:latest`.
- The entrypoint assumes the proxy binary is available at
  `/usr/local/bin/docker-socket-proxy`.
- The proxy policy assumes the host launcher provides accurate
  `ALLOWED_MOUNT_BASE` and `ALLOWED_RW_BASE` values.
- The Pdb MCP server assumes Docker Compose is available inside the dev
  container.
- The launcher currently assumes a macOS host for keychain-based auth fallback
  (`AI_CLI_GITHUB_TOKEN` and `OPENAI_API_KEY`), because it shells out to
  `security find-generic-password`.

That last point matters for portability changes. If a task involves Linux-host
support for Codex auth fallback, the host launcher is the primary edit surface.
