# Learnings

Decisions and constraints that every task must respect. Add to this file when
a task settles a question or uncovers a constraint.

## Constraints

- **`bin/claude` is a single self-contained file.** It is installed with
  `curl … | tee /usr/local/bin/claude-podman` and `--self-update` re-fetches
  only that one file. Any data it needs (APK groups, the git-identity init
  script, the clipboard shim) must be embedded in it, not shipped as sibling
  files.
- **Nothing that configures a session may live in a path the container can
  write.** The container gets `$PWD`, `~/.claude` and `~/.claude.json`
  read-write, so a config file in any of those lets one session escalate the
  next (extra mounts, `--privileged`). Profiles and build scripts are read
  from outside those paths, and the wrapper refuses them otherwise.
- **No X11 socket, Wayland socket, or other desktop IPC is ever mounted into
  the container, not even as an opt-in.** `/tmp/.X11-unix` + `DISPLAY` gives
  the container keystroke and screen access to the whole desktop session.
  Clipboard support goes through a narrow, copy-only bridge (task 07).
- **Secrets never land in image layers.** Anything passed with `--init-env`
  belongs to run-time init scripts only; build-time scripts (task 04) get no
  host environment.
- The image is Alpine (musl). The base image contains only `bash curl libgcc
  libstdc++ ripgrep`; notably **no `git`**.
- Users may have podman without buildah. Anything the wrapper builds at run
  time uses `podman build`, not buildah. CI keeps using buildah.
- `bin/claude` uses tab indentation and `case`-based argument parsing; new
  options follow that style and are listed in `--help` and the README.

- **Networks the wrapper creates use `--disable-dns` on purpose** (user,
  2026-12-31): needed on an on-prem network that blocks DNS. Do not remove it.
  Name lookup between containers needs a network the user created beforehand.

## Decisions

- `REPO_NAME` in `bin/claude` points at this fork (`cbarreholm`), whose image has
  `bash`; upstream's image failed without it. Leave that line out of upstream PRs.

- Task 01 adds `--dry-run`, which prints the podman commands instead of
  running them. Later tasks test the wrapper through it
  (`tests/test-wrapper.sh`) so the tests run without podman.
- The container name keeps its random suffix under `--dry-run`; tests match it
  with a pattern (`NAME_RE` in `tests/test-wrapper.sh`).
- Prebuilt images are a small curated set of flavors in CI plus transparent
  local caching in the wrapper — never every combination of APK groups.
- Init scripts split into build-time (`--build-script`, baked into a cached
  image, no secrets) and run-time (`--init-script`, every start, may receive
  `--init-env`).

## Open questions

- Known (from the user, 2026-10-22): Claude Code's copy did **not** work in
  the container without the X11 mount; the Pontis wrapper mounted
  `/tmp/.X11-unix` + `DISPLAY` + `xclip` for exactly that reason. So OSC 52
  can't be relied on, and task 07's bridge must serve Claude Code's own
  `/copy`. Still open: which env vars make Claude Code choose `xclip`, and
  whether a fake `DISPLAY` (no socket) is enough to make it use the shim.
- The user's terminal is Terminator. It is VTE-based, and VTE (as far as
  known) does not implement OSC 52 clipboard writes, which likely explains why
  copy failed without X11. Verify this rather than assume it. The user has
  another Claude session that worked through the original X11 fix. Ask the
  user to query it for details when task 07 starts.
