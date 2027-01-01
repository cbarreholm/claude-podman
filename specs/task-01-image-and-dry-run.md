# Task 01: `--image` option and `--dry-run` test harness

Requirements: REQ-01, REQ-08
Depends on: nothing

## Goal

1. Let the user run any image with `--image NAME`.
2. Add `--dry-run`, which prints every podman command the wrapper would run
   instead of running it. Use it to build `tests/test-wrapper.sh`, a test suite
   for argument handling that needs no podman.

## Context

`bin/claude` can only pick between `ghcr.io/$REPO_NAME/claude-code:latest` and
`--local` (`localhost/claude-code:latest`). Tasks 04 and 06 produce other
images, and users with their own derived images have no way to run them.

All the wrapper logic is currently testable only by starting real
containers (`tests/test-image.sh` test 5). Every later task changes argument
handling, and needs a cheap way to assert what the wrapper would do.

## Requirements

- `--image NAME` sets the image. It overrides the default and `--local`,
  whichever comes last on the command line wins.
- `--dry-run` prints each podman invocation as a single shell-quoted line
  (`printf '%q '`) to stdout, in the order it would run, and exits 0.
  It covers: `podman network exists/create`, `podman run`, the `apk add`
  exec, every init-script `cp`/`exec`, and `podman container attach`.
- Under `--dry-run` the wrapper never calls podman, including the
  `network exists` check. It prints the `network create` line with a
  `# if missing` comment instead.
- `--dry-run` must be usable together with every other option and placed
  anywhere among them.
- `--help` lists both options; the README mentions `--image`.
- Behaviour without `--dry-run` is unchanged.

## Design

- Route all podman calls through one helper, e.g.

  ```bash
  pm() {
  	if [ -n "$DRY_RUN" ]; then
  		printf '%q ' podman "$@"
  		echo
  	else
  		podman "$@"
  	fi
  }
  ```

  `PODMAN_ARGS`, `DNS_ARGS` and `NETWORK_ARG` are word-split today
  (`$PODMAN_ARGS` unquoted). Keep that behaviour; changing it to arrays is out
  of scope.
- `--version` keeps calling podman directly (it is not a session start).
- The container name contains a random suffix; tests must match it with a
  pattern, or the wrapper can honour `CLAUDE_PODMAN_NAME` for a fixed name.
  Pick one and note it in `memory/learnings.md`.

## Files

- `bin/claude`
- `tests/test-wrapper.sh` (new, executable, same style as
  `tests/test-image.sh`: `run_test`, PASS/FAIL counters, non-zero exit on
  failure)
- `.github/workflows/build-and-push.yml`: run `tests/test-wrapper.sh` before
  the build step
- `README.md`

## Acceptance criteria

- `bin/claude --dry-run` prints a `podman run` line containing the default
  image and `podman container attach`, and calls no podman (verify with
  `PATH` containing a `podman` stub that fails if invoked).
- `bin/claude --local --image foo/bar:1 --dry-run` uses `foo/bar:1`;
  `bin/claude --image foo/bar:1 --local --dry-run` uses
  `localhost/claude-code:latest`.
- `--network n --dry-run` prints `network create n` and `--network n` on the
  run line.
- `--apk-packages a,b --dry-run` prints an exec with `apk add a b`.
- `--init-script x.sh --init-script y.sh --dry-run` prints copy and exec for
  both, in order.
- `tests/test-wrapper.sh` covers all of the above and passes locally and in
  CI.

## Out of scope

- Converting the string-built argument lists to arrays.
- Any other new option.
