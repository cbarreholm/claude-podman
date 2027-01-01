# Task 07: Copy-only clipboard bridge

Requirements: REQ-07
Depends on: task 01 (for tests only)

## Goal

Let Claude put text on the host clipboard ("copy that command for me",
`/copy`) without mounting the X11 or Wayland socket, and without ever letting
the container *read* the host clipboard.

## Context

The Pontis wrapper mounts `/tmp/.X11-unix` and forwards `DISPLAY` so `xclip`
works. That gives the container full X11 client access: it can log
keystrokes, capture the screen and read the clipboard of the whole desktop
session. It is ruled out entirely, not even as an opt-in (see
`memory/learnings.md`).

Two kinds of clipboard use need covering:

1. **Claude Code's own clipboard features** (e.g. `/copy`). **Known: these
   did not work without the X11 mount.** That's why the Pontis wrapper added
   it. So OSC 52 (an escape sequence the *terminal* turns into a clipboard
   write) is either not emitted inside the container, or not honoured by the
   terminal/multiplexer in use, and Claude Code shells out to
   `xclip`/`wl-copy` when it detects a display. The bridge must cover this
   case. It is not optional.
2. **The agent running `xclip`/`wl-copy` in a tool call.** Tool processes don't
   write to the terminal, so OSC 52 can't reach the host from there.

Pasting text *into* Claude already works via the terminal's paste and needs
no clipboard access.

## Step 1: Investigate (record results in `memory/learnings.md`)

Starting point: `/copy` without the X11 mount does not reach the host
clipboard, and with `DISPLAY` + `/tmp/.X11-unix` + `xclip` it does. The
user's terminal is **Terminator** (VTE-based). As far as known, VTE does not
implement OSC 52, which would explain the failure. Confirm it.

Before starting, ask the user to get details from the Claude session that
worked out the original X11 fix: what was tried, what failed, and which env
vars mattered. It may answer most of this step.

- **How Claude Code picks its copy method:** which env vars does it check
  (`DISPLAY`, `WAYLAND_DISPLAY`, `TERM`, `TMUX`, `SSH_*`, …) and which
  commands does it run? Check with logging stubs named `xclip`, `xsel`,
  `wl-copy`, `wl-paste` on PATH, with `strace -f -e execve`, and by flipping
  each env var.
- **Does a fake display trigger the shims?** Does setting `DISPLAY` to a
  display that doesn't exist (no socket mounted) make Claude Code use the
  shim `xclip`? If so, the wrapper sets that variable when `--clipboard` is
  on. Confirm that no real X client can connect, because there is no socket.
- **Why OSC 52 fails:** is it not emitted at all in this setup, or emitted but
  dropped by the terminal or multiplexer? Note the terminal used. If a
  setting or terminal option makes it work, document it in the README as a
  zero-privilege alternative, but still build the bridge.
- **Image paste (Ctrl+V):** which command does it call? The shim makes it
  fail cleanly.

## Requirements

- `--clipboard` enables the bridge (off by default). It can live in a
  profile.
- **Container side:** the wrapper installs shims named `xclip`, `xsel`,
  `wl-copy`, `wl-paste`, `pbcopy` and `pbpaste` in a directory on PATH ahead of `/usr/bin`. They
  are embedded in `bin/claude` and installed by root at start, so the
  container user can't modify them. Each shim:
  - Handles copy invocations (`xclip -i`, `xclip -selection clipboard`
    without `-o`, `xsel -b -i`, plain `wl-copy`, `pbcopy`). It reads stdin (or
    `wl-copy`'s text arguments) and writes it atomically (temp file + `mv`)
    into the drop directory.
  - For any read invocation (`xclip -o`, `xsel -o`, `wl-paste`, `pbpaste`) exits non-zero with
    "clipboard read is disabled in claude-podman".
  - Rejects non-text targets (`-t image/png`).
- If step 1 shows Claude Code needs `DISPLAY`/`WAYLAND_DISPLAY` set before it
  calls the clipboard tools, `--clipboard` sets it in the container to a
  value with no socket behind it (e.g. `DISPLAY=:99`).
- **Drop directory:** a per-session directory created by the wrapper with
  `mktemp -d` and mounted at `/run/claude-clipboard`. Only that directory is
  mounted, nothing else.
- **Host side:** the wrapper starts a background loop before `attach` and
  kills it in an `EXIT` trap, together with the drop directory. The loop:
  - Polls every 0.5 s (or uses `inotifywait` when available). Polling also
    works across the podman-machine VM on macOS, where FIFOs and inotify
    over virtiofs do not.
  - Takes the newest file. Drops it if it is over 1 MiB or not valid UTF-8.
    Otherwise passes it to the first available host tool: `wl-copy` (if
    `WAYLAND_DISPLAY`), `xclip -selection clipboard -i` (if `DISPLAY`),
    `xsel -b -i`, `pbcopy`. Then deletes the file.
  - If no host tool exists, `--clipboard` aborts at start with a hint about
    which one to install.
  - Prints one line on the host terminal's stderr per copy
    (`[clipboard] copied 123 bytes`). Optionally also runs `notify-send` when
    available.
- README: a "Clipboard" section explaining why X11 isn't mounted, what
  `--clipboard` does and doesn't do, and the remaining risk. Claude can
  replace your clipboard contents, so check before pasting into a shell.
  Point to the terminal's OSC 52 setting if step 1 shows it matters.

## Files

- `bin/claude`
- `tests/test-wrapper.sh` (dry-run shows the mount and the shim install; a
  unit test for the host loop with a fake `wl-copy` on PATH)
- `README.md`

## Acceptance criteria

- `/copy` in Claude Code puts the response on the host clipboard, with no
  X11 mount. This is the case that used to need it.
- `echo hi | xclip -selection clipboard` in the container puts `hi` on the
  host clipboard within about a second.
- `xclip -o`, `xsel -o`, `wl-paste` in the container fail with the disabled
  message.
- `podman inspect` of the session shows no `/tmp/.X11-unix`, no Wayland
  socket, and no mount besides the usual ones plus `/run/claude-clipboard`.
  If `DISPLAY` is set, it is the fake value, and nothing listens on it.
- After the session ends, the host loop is gone and the drop directory is
  deleted, including on Ctrl+C and on init-script failure.
- A 2 MiB write is dropped with a message, not copied.

## Out of scope

- Host → container clipboard (read/paste) in any form.
- Image copy or paste. To share an image with Claude, save it into the
  project directory.
