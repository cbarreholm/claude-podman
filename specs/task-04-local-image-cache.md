# Task 04: Local image cache and `--build-script`

Requirements: REQ-04
Depends on: task 01 (for tests only). Covers `--apk-groups` too if task 03 is
done; works without it.

## Goal

Stop installing the same packages and tools on every start. The wrapper
builds a derived image once, tags it by a hash of what went into it, and
reuses it until any input changes.

## Context

Today `--apk-packages` runs `apk update && apk add …` in every new container,
and install-type init scripts (the Pontis `golangci-lint`, `gomigrate`)
download tools on every start. That makes startup slow, needs network access,
and can install a different version each time.

Init scripts do two different jobs, and only one of them can be cached:

- **Build-time**: install things. Deterministic, needs no secrets. Can be baked.
- **Run-time**: need the live session or secrets (git identity, launching the
  HumanLayer daemon in `examples/init-humanlayer.sh`). Must run every start.

## Requirements

- New option `--build-script FILE` (repeatable, ordered): a script run as
  root while *building* the cached image. `--init-script` keeps its current
  run-time meaning.
- Caching is on by default when there are any APK packages (from
  `--apk-packages` or `--apk-groups`) or build scripts. `--no-cache` restores
  today's behaviour: install packages at start, run build scripts as init
  scripts at start (before the `--init-script` ones).
- Cache key: SHA-256 over
  1. the base image's ID (`podman image inspect --format '{{.Id}}'`),
  2. the sorted, de-duplicated package list,
  3. the content of each build script, in order.
  Tag: `localhost/claude-podman-cache:<first 16 hex chars>`.
- If the tag exists, run it. Otherwise build it with `podman build` from a
  generated Containerfile (`FROM <base>`, `RUN apk add --no-cache …`, then
  `COPY` + `RUN` per build script, ending with `USER claude`), and keep the
  base image's entrypoint, env and user. Use a temporary build context dir
  containing only the build scripts.
- Before computing the key, make sure the base image is present locally
  (`podman image exists` → `podman pull` if missing). Don't pull on every
  start; `--pull` forces a pull, and the new base ID changes the key, which
  triggers a rebuild.
- `--rebuild` ignores an existing tag and rebuilds.
- Build scripts get no host environment and `--init-env` is not available to
  them. Document why: anything they see can end up in an image layer.
- Label cached images (`io.github.claude-podman.cache=1`) and print a hint
  in `--help`/README for pruning:
  `podman image prune --filter label=io.github.claude-podman.cache=1`.
- Build output goes to stderr. A failed build aborts before `podman run`.
- `--dry-run` prints the computed tag and, if it would build, the
  Containerfile and the `podman build` line.
- Works with podman alone; buildah is not required.

## Design

- `podman build -f Containerfile <ctxdir>`; add `--label` for the label.
  Delete the context dir with a `trap`.
- `sha256sum` is available on Linux hosts; macOS has `shasum -a 256`. Detect
  which one exists.
- The run-time `apk add` path stays in place for `--no-cache`.

## Files

- `bin/claude`
- `tests/test-wrapper.sh`
- `README.md` (new section "Faster starts: the image cache"; update the
  "Customizing the runtime" section to explain build vs init scripts)
- `examples/`: if useful, a tiny `build-*.sh` example (e.g. installing a
  pinned `golangci-lint`)

## Acceptance criteria

- Two `--dry-run` runs with the same packages in a different order produce
  the same tag; adding a package or editing a build script changes it.
- With a real podman: the first start with `--apk-packages shellcheck`
  builds, the second starts without running `apk` and has `shellcheck`.
- `--no-cache --apk-packages shellcheck --dry-run` shows today's exec-time
  `apk add` and no build.
- A build script that exits non-zero aborts the start with its output shown.
- `--init-env` values never appear in `podman history` of a cached image.

## Out of scope

- Caching images in a registry or sharing them between machines.
- Automatic garbage collection of old cache images.
