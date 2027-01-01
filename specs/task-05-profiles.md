# Task 05: `--profile` stored outside the sandbox

Requirements: REQ-05
Depends on: task 01 (for tests only). Profiles can use whatever options exist;
they get more useful once 02, 03 and 04 are done.

## Goal

Replace per-project wrapper scripts (`claude-database.sh` sourcing
`claude-pontis-common.sh`) with named profiles. `claude-podman --profile db`
loads a stored list of options. The container must not be able to change
any profile.

## Context

The Pontis wrappers each set a few variables and source a shared script that
turns them into flags, mounts and a working directory. Most of that is just
"a saved command line plus a directory to start in".

**Security constraint** (see `memory/learnings.md`): the container can write
`$PWD`, `~/.claude` and `~/.claude.json`. A config file in any of them
would let one session give the next one more access. So there must be no
`.claude-podman` file in the project directory.

## Requirements

- Profiles live in `${XDG_CONFIG_HOME:-$HOME/.config}/claude-podman/profiles/NAME`.
  `NAME` may only contain `[A-Za-z0-9._-]` and must not start with `.`.
- File format: one option per line, written exactly as on the command line,
  with the value as the rest of the line, e.g.

  ```
  # pontis-database
  --chdir ~/source/tpl/pontis/database
  --apk-groups shell-tools,build,python,xml,bats,prose,doc-reading,go,postgres,shell-lint
  --build-script golangci-lint.sh
  --git-identity
  --network pontis-database-network
  --dns 1.1.1.1,8.8.8.8
  --podman-arg -v ~/source/tpl/pontis/.workdirs/pontis-database:/home/claude/workdir
  ```

  - Blank lines and lines starting with `#` are ignored.
  - The first space separates the option from its value. The value is taken
    literally, so spaces and quotes are not interpreted. A leading `~/` in a
    value expands to `$HOME/`.
  - Relative paths for `--init-script` and `--build-script` resolve against
    the profile's directory.
  - Never `eval` or `source` the file.
- Options from the profile come first, then command-line options, so the
  command line can add to or override them. `--profile` may appear only once.
- New option `--chdir DIR`: `cd` to DIR before anything else, so it becomes the
  mounted `$PWD`. Allowed both in a profile and on the command line.
- Before loading a profile the wrapper refuses (exit non-zero, clear message)
  when:
  - the profile file, or any init/build script it references, is inside the
    current or `--chdir` directory, `~/.claude`, or `~/.claude.json`.
    Compare `realpath`s.
  - the file is not owned by the current user, or is group- or
    world-writable.
- `--list-profiles` prints the available profile names.
- `--help` and README: a "Profiles" section with the format, the location,
  why it can't live in the project, and the Pontis example above. That
  example is the migration path for `claude-database.sh`.

## Design

- Parse the profile into an array and prepend it to `"$@"` before the main
  `while` loop (`set -- "${profile_args[@]}" "$@"`), so there is a single
  parsing path. `--profile` must therefore be handled in a pre-pass.
- The persistent scratch mount (`/home/claude/workdir`) stays a plain
  `--podman-arg -v`. No dedicated option for it.

## Files

- `bin/claude`
- `tests/test-wrapper.sh` (use a temporary `XDG_CONFIG_HOME`)
- `README.md`
- `examples/profile-example` (commented sample profile)

## Acceptance criteria

- A profile containing `--network n` plus `--profile p --network m --dry-run`
  on the command line results in network `m`.
- Values with spaces survive (`--podman-arg -v /a b:/c` stays one argument to
  `--podman-arg`).
- A profile stored at `$PWD/x` (e.g. via a symlink from the profiles dir) is
  refused. So is one referencing `--init-script ./setup.sh` that resolves
  into `$PWD`.
- A world-writable profile is refused.
- `--profile ../evil` is refused by the name check.
- `--chdir /tmp --dry-run` shows `-v /tmp:/tmp -w /tmp`.

## Out of scope

- Profile inheritance or includes.
- Per-directory automatic profile selection.
