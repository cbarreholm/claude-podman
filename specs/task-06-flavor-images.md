# Task 06: CI-built flavor images

Requirements: REQ-06
Depends on: task 03 (flavors are defined as APK groups). Uses `--image` from
task 01 in the docs.

## Goal

Publish a few ready-made images built on top of the base image, so common
setups start instantly with no local build:
`ghcr.io/<owner>/claude-podman/claude-code-<flavor>:<version>`.

## Context

Task 04 caches images locally, but each machine still builds once, and some
groups are big (`pdf-export` pulls texlive). CI already builds and pushes the
base image with buildah (`devops/build-image.sh`,
`.github/workflows/build-and-push.yml`).

Publishing every combination of groups isn't feasible. Ship a small,
deliberately chosen set.

## Requirements

- Flavors file `devops/flavors` — one flavor per line, `name: group group …`:

  ```
  dev: shell-tools build
  go: shell-tools build go shell-lint ci-lint
  python: shell-tools build python shell-lint ci-lint
  docs: shell-tools build prose doc-reading pdf-export
  ```

  The exact set is a choice for the maintainer. Keep it at about five or fewer.
- `devops/build-flavor.sh FLAVOR BASE_IMAGE` resolves the groups to packages
  with `bin/claude --list-apk-groups`, so the wrapper stays the single source
  of truth. It builds `FROM BASE_IMAGE` with buildah, runs
  `apk add --no-cache`, keeps the base's entrypoint, env and user, and sets
  OCI annotations like the base (title `claude-code-<flavor>`, description
  listing the groups).
- Tags: `<claude version>` (same as base) and `latest`.
- Workflow:
  - After the base image is built and tested, build each flavor in a matrix
    job (or loop), test it, push it on `main` only.
  - Add `schedule:` (weekly) so Alpine security fixes reach published images
    even without commits.
  - Pull requests build and test but don't push.
- `tests/test-image.sh` accepts an image name and an optional list of
  commands that must exist. The flavor job checks, for example, `go version` /
  `python3 --version` / `pandoc --version`.
- README: "Prebuilt flavors" section with the table and usage:
  `claude-podman --image ghcr.io/evancarroll/claude-podman/claude-code-go:latest`.
  Mention that adding `--apk-packages` on top of a flavor still works, and
  with task 04 is cached on top of it.

## Files

- `devops/flavors` (new)
- `devops/build-flavor.sh` (new)
- `.github/workflows/build-and-push.yml`
- `tests/test-image.sh`
- `README.md`

## Acceptance criteria

- `devops/build-flavor.sh go localhost/claude-code:latest` builds locally and
  the result has `go` and runs `claude --version`.
- A group name in `devops/flavors` that `--list-apk-groups` doesn't know
  fails the build.
- Workflow on a PR: base + all flavors build and pass tests, nothing pushed.
- Workflow on `main` / schedule: all images pushed with both tags.

## Out of scope

- Multi-arch images (only if the base image becomes multi-arch).
- A `--flavor` shorthand in the wrapper. Possible later, not now.
