# Agent instructions

Guidance for Cloud Agents and other automated contributors working in this repo.

**ai-cli-container** is a portable Docker-based development container for Claude Code, Codex, and Gemini CLI with a default-deny Docker socket proxy and bundled plugin/MCP tooling.

- [README.md](README.md) — features, install, usage, and security model
- [memory_bank/](memory_bank/) — persistent project context for agents

## Memory bank

Persistent project context lives in `memory_bank/` at the repo root:

- `README.md` — reading order and fast orientation for this folder
- `repo-overview.md` — purpose, what is shipped, and intentional out-of-scope areas
- `architecture.md` — runtime model, startup flow, trust boundaries, and interactions
- `components.md` — file-by-file ownership and where change categories belong
- `development-workflows.md` — playbooks for features, launch behavior, and Docker policy
- `testing-and-validation.md` — existing tests, how to run them, and expected validation
- `agent-guidance.md` — decision heuristics and security-sensitive change discipline
- `codingStandards.md` — Core Tech Python style rules for this repo's Python code

Read only the files relevant to the task (including `codingStandards.md` when editing Python). When the tool supports a subagent, use one to pull out the relevant parts instead of loading the whole folder.

Update the relevant `memory_bank/` docs when your work changes behavior, decision rules, or how the repo is understood.

## Setup and everyday commands

```bash
make build     # builds ai-cli:latest (from inside the container with the classic Docker builder, pass --build-arg TARGETARCH=...)
make update    # rebuilds with --no-cache
make install   # builds and installs claude-container, codex-container, gemini-container to ~/.local/bin and support assets to ~/.local/share/ai-cli-container
make test      # builds docker-socket-proxy/Dockerfile (python:3.12-slim with pytest, pytest-cov, pytest-asyncio) and runs test_docker_socket_proxy.py with --cov=docker_socket_proxy --cov-fail-under=100
python3 -m pytest container-plugin/test_pdb_mcp_server.py   # Pdb MCP server unit tests
bash -n ai-cli-container                                     # shell syntax check for launcher
bash -n start-ai-cli                                         # shell syntax check for entrypoint
```

This repo currently has no `.github/workflows/` CI, no configured linter/formatter/type-checker, and no private package credentials required for builds.

## After changing code

Run the validation commands relevant to the changed layer before every commit:

- `docker-socket-proxy/` — `make test`
- `container-plugin/` — `python3 -m pytest container-plugin/test_pdb_mcp_server.py`
- shell scripts (`ai-cli-container`, `start-ai-cli`) — `bash -n ai-cli-container` and `bash -n start-ai-cli`
- `Dockerfile` — `make build`

Coverage gate: `docker-socket-proxy/Dockerfile` (`make test`) enforces `--cov-fail-under=100` on `docker_socket_proxy.py`. There is no CI workflow or configured coverage gate for `container-plugin/pdb_mcp_server.py` or the Bash scripts.

## Git workflow

The default branch is `main`. Prefer rebase over merge when bringing a branch up to date.

### Squash commits

When asked to squash branch commits into one:

```bash
git fetch origin main
git reset --soft origin/main
git commit -m "<single descriptive message>"
git push --force-with-lease origin <branch-name>
```

### When the PR says "needs rebase"

This repo uses `main`.

```bash
git fetch origin main
git rebase origin/main
git push --force-with-lease origin <branch-name>
```

On conflicts: resolve, `git add`, `git rebase --continue`, then force-push.

## Pull requests

This repo has no `.github/PULL_REQUEST_TEMPLATE.md`. Write a clear description of the problem, solution, and how you validated the change.

### Check for code review comments

After pushing, address unresolved feedback. `gh pr view --comments` does not show resolved threads — use GraphQL (`mp-review-bot` posts most comments):

```bash
gh api graphql -f query='
{ repository(owner: "Media-Platforms", name: "ai-cli-container") {
    pullRequest(number: PR_NUMBER) {
      reviewThreads(first: 50) {
        nodes { isResolved path comments(first: 1) { nodes { author { login } body } } }
      }
    }
  }
}' --jq '.data.repository.pullRequest.reviewThreads.nodes[]
  | select(.isResolved == false) | "\(.path)\t\(.comments.nodes[0].body)"'
```

Fix, push, then resolve threads via `ManagePullRequest` `resolve_comment`. Do not ignore `CHANGES_REQUESTED`.

An approval only covers the commit it was made on. Compare `.commit_id` from `gh api repos/Media-Platforms/ai-cli-container/pulls/PR_NUMBER/reviews` against `HEAD`.

## Releases / base images

Images are built and installed locally via `make build` / `make install` / `make update`. This repo is not deployed to Kubernetes and is not scanned by Wiz in CI.

Base images: `debian:bookworm-slim` and `node:bookworm-slim` in `Dockerfile`; `python:3.12-slim` in `docker-socket-proxy/Dockerfile`.

## What an agent must never do

- Weaken the Docker socket proxy's default-deny policy or add broad endpoint allowlists
- Grant `dev` sudo or run the main tool as root
- Add host mounts, env pass-through, or credential-reading fallbacks without explicit security justification and negative tests
- Commit secrets or host credentials
- Merge or approve PRs
