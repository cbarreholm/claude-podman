# Task 02: `--git-identity`

Requirements: REQ-02
Depends on: task 01 (for tests only)

## Goal

`--git-identity` makes commits created in the container carry the host user's
`user.name` and `user.email`, with the name marked as Claude's, e.g.
`Jane Doe (Claude)`. It replaces the external `install-git-identity.sh` the
Pontis wrapper uses.

## Context

The container's home directory is not mounted, so git inside it has no
identity: commits fail, or get whatever the user configures by hand each
session. `claude-pontis-common.sh` solves this by exporting
`GIT_USER_NAME`/`GIT_USER_EMAIL`, forwarding them with `-e`, and running an
init script that lives outside this repo.

`bin/claude` ships as a single file (see `memory/learnings.md`), so the init
logic must be embedded in it.

## Requirements

- `--git-identity` reads `git config --global user.name` and `user.email` on
  the host. If either is empty, abort before starting the container with a
  message naming the missing key.
- In the container, it writes `/home/claude/.gitconfig` owned by `claude`
  with:
  - `user.name` = host name + suffix (default ` (Claude)`)
  - `user.email` = host email
- `--git-identity-suffix TEXT` changes the suffix; an empty string means no
  suffix.
- It runs after `--apk-packages` and before the `--init-script` scripts, so
  init scripts can rely on the identity existing.
- If `git` is not installed in the container, it still writes the file (git
  may be installed by a later init script). It does not fail.
- Values reach the container through the environment (`podman exec -e VAR`,
  the same way `--init-env` does), never through argv, so they don't show up
  in `ps` and need no shell quoting.
- `--help` and the README document the option, including that the base
  image has no `git` (add it with `--apk-packages git`).

## Design

- Write the file with `git config --file` if git is present, otherwise with a
  heredoc. Either way, run as `--user claude` so ownership is right without a
  `chown`. Names with quotes, backslashes or non-ASCII characters must round
  trip. Test that.
- Keep the embedded script short and inline (a `bash -c '…'` string or a
  heredoc piped to `podman exec -i`).

## Files

- `bin/claude`
- `tests/test-wrapper.sh`
- `README.md`

## Acceptance criteria

- With `HOME` pointing at a temporary dir whose `.gitconfig` sets name and
  email, `--git-identity --dry-run` prints an exec that forwards the two env
  vars and runs as `claude`, ordered after `apk add` and before init scripts.
- Missing `user.email` on the host makes the wrapper exit non-zero before any
  `podman run` line.
- Manual check with a real container:
  `claude-podman --apk-packages git --git-identity` then
  `git -C /tmp/x init && git -C /tmp/x commit --allow-empty -m t && git -C /tmp/x log -1 --format='%an <%ae>'`
  shows `<host name> (Claude) <host email>`.

## Out of scope

- Forwarding `secrets.*` (git-secrets) or other git config keys. A profile
  with its own init script (task 05) covers project-specific needs like this.
- Commit signing.
