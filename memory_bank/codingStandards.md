# Coding standards

These rules apply to all code and test files, and every PR review checks them. `ai-cli-container` does not currently run `ruff` or `isort` in CI (there is no `.github/workflows/`), so contributors and reviewers check these rules directly on Python code in `docker-socket-proxy/` and `container-plugin/`.

## Formatting

- Code lines are at most 100 characters, including in tests. Refactor any line that is longer.
- Match the wrap style of the file you edit. `README.md` and existing `memory_bank/` files hard-wrap prose; leave that wrap in place. In a new Markdown file, write each paragraph or list item on one line. Do not reflow fenced code, tables, or command blocks.
- Every file ends with exactly one newline. No line has trailing whitespace, and blank lines contain no whitespace.
- Use single quotes for strings, unless the string contains a single quote.
- Don't put parentheses around a tuple that fits on one line: `interfaces = VideoRecord, Media`, not `interfaces = (VideoRecord, Media)`.

## Names

- Module-level globals are `ALL_CAPS`. All other names are `snake_case`.
- Don't start method names with `_` to mark them private. A method is either called from outside its class or it isn't, and callers end up reaching into "private" methods anyway.
- Don't prefix a method with `get_` when its name is already a noun. Write `merge_sha` or `current_sha`, not `get_current_merge_sha`. Keep `get_` for methods that do significant work beyond a lookup, such as `get_resources` or `get_cached`.

## Order and imports

- Functions and methods appear in top-down call order: a caller comes before the functions it calls, so the file reads from top to bottom. If `process_event` calls `invalidate_sha`, `process_event` is defined first. Reviewers check this on every PR.
- All imports go at the top of the file, in tests too. The only exception is an import that would otherwise be circular, and it needs a comment that says so, starting `# Avoid circular import:`.

## Expressions and types

- Don't use a walrus (`:=`) in a condition when the variable is used after the condition: in the `if` body, on a later line, or in a comprehension's output expression. Assign on its own line, then test: `name = find_key(entry, 'name')` and then `if not name: return None`. A walrus is fine only when the value is used inside the condition itself.
- Write `T | None`, not `Optional[T]`, and `T1 | T2`, not `Union[T1, T2]`.
- Use the built-in `dict` and `list`, not `typing.Dict` or `typing.List`.

## Logging

- Pass logger arguments for %-formatting: `logger.info('Skipping subscription for: %s', domain_resource)`, not an f-string.

## Comments

- Don't add comments that only record a point-in-time decision (for example why one event type is absent from a list). Comments must have lasting informative value about the code as it is. Prefer clear names and `memory_bank/` docs for durable rationale.

## Tests and docs

- For `docker_socket_proxy.py`, coverage must stay at 100%. `make test` builds `docker-socket-proxy/Dockerfile` and runs pytest with `--cov=docker_socket_proxy --cov-fail-under=100`, so a task that changes the proxy isn't done until every new code path is covered.
- Cover changed code with unit tests. For the Docker socket proxy, prefer `make test`. For the Pdb MCP server, run `python3 -m pytest container-plugin/test_pdb_mcp_server.py`. See [testing-and-validation.md](testing-and-validation.md).
- Keep `README.md` and the `memory_bank/` file that describes the code you changed up to date.
