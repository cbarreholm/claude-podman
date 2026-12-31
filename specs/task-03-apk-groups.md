# Task 03: Embedded APK groups and `--apk-groups`

Requirements: REQ-03
Depends on: task 01 (for tests only)

## Goal

Let users ask for toolchains by purpose (`--apk-groups go,python`) instead of
listing Alpine package names, using groups that ship with the wrapper.

## Context

`claude-pontis-common.sh` keeps a `declare -A APK_GROUP` table. It's the most
reusable part of that script. Moving it into `bin/claude` gives everyone the
same names, and gives task 06 (flavor images) and task 04 (cache) one source
of truth.

`bin/claude` must stay a single file, so the table lives inside it.

## Requirements

- `bin/claude` contains a group table. Initial groups, taken from the Pontis
  script without `clipboard` (see task 07):

  | Group | Packages |
  |-------|----------|
  | `shell-tools` | jq yq grep findutils coreutils sed gawk diffutils |
  | `build` | make git |
  | `python` | python3 py3-yaml py3-jsonschema |
  | `xml` | libxml2-utils |
  | `bats` | bats bats-assert bats-file bats-support |
  | `prose` | vale |
  | `doc-reading` | poppler-utils imagemagick |
  | `pdf-export` | pandoc texlive-xetex texmf-dist-latexextra texmf-dist-fontsrecommended texmf-dist-latexrecommended |
  | `go` | go |
  | `ci-lint` | actionlint yamllint |
  | `shell-lint` | shellcheck |
  | `tofu` | opentofu |
  | `postgres` | postgresql-client |

  Check that every package exists in the Alpine branch the base image uses
  (`docker.io/alpine:latest`; some, e.g. `opentofu` and `vale`, may only be in
  `community` or `testing`). Drop any that don't exist and record that in
  `memory/learnings.md`.
- `--apk-groups LIST` (comma or space separated) expands the groups and
  merges the result with `--apk-packages`, removing duplicates. Both options
  may be given; the existing single `apk add` exec installs the union.
- An unknown group name aborts before `podman run` and lists the known groups.
- `--list-apk-groups` prints `group: pkg pkg …` one per line and exits.
  Task 06 reads this, so keep the format stable and document it.
- No groups are installed by default. (The Pontis "always" groups become part
  of that user's profile, task 05.)
- `--help` and the README document the option and the table.

## Design

- Bash associative array, iterated in a fixed order for `--list-apk-groups`
  (keep a separate ordered list of names; associative array order is
  unspecified).
- Resolve groups after argument parsing, so `--apk-groups` and
  `--apk-packages` can come in any order and be repeated. Repeating either
  option appends rather than replaces. Note this as a behaviour change for
  `--apk-packages` in the README.

## Files

- `bin/claude`
- `tests/test-wrapper.sh`
- `README.md`

## Acceptance criteria

- `--apk-groups go,bats --apk-packages jq --dry-run` prints one `apk add`
  with `go bats bats-assert bats-file bats-support jq`, each once.
- `--apk-groups nope --dry-run` exits non-zero, prints the known groups and
  no `podman run` line.
- `--list-apk-groups` output contains every group in the table, one per line.
- A real run with `--apk-groups shell-lint` gets `shellcheck` on PATH.

## Out of scope

- User-defined groups (a profile can list packages directly).
- Caching the installed packages (task 04).
