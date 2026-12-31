# Implementation Plan

Generalizes the per-project wrapper pattern from `claude-database.sh` /
`claude-pontis-common.sh` into `bin/claude`, adds prebuilt and cached images,
and replaces the X11 clipboard mount with a safe alternative.

Read `memory/learnings.md` before starting any task.

## Requirements

| ID | Requirement |
|----|-------------|
| REQ-01 | The wrapper can run any image, not only the default remote one and `localhost/claude-code:latest`. |
| REQ-02 | Commits made in the container carry the host user's git identity, marked as made by Claude. |
| REQ-03 | Common Alpine package sets can be requested by name instead of listing packages. |
| REQ-04 | Requested packages and tool installs do not have to be fetched on every start. |
| REQ-05 | A project's full set of options can be stored once and reused, without a hand-written wrapper script and without the container being able to change it. |
| REQ-06 | Ready-made images with common toolchains are published alongside the base image. |
| REQ-07 | Claude can put text on the host clipboard without the container getting access to the display server. |
| REQ-08 | Wrapper behaviour is testable without starting containers. |

## Tasks

| Task | Description | Spec | Requirements |
|------|-------------|------|--------------|
| [x] 01 | `--image` option and `--dry-run` test harness | [task-01-image-and-dry-run.md](../specs/task-01-image-and-dry-run.md) | REQ-01, REQ-08 |
| [ ] 02 | `--git-identity` | [task-02-git-identity.md](../specs/task-02-git-identity.md) | REQ-02 |
| [ ] 03 | Embedded APK groups and `--apk-groups` | [task-03-apk-groups.md](../specs/task-03-apk-groups.md) | REQ-03 |
| [ ] 04 | Local image cache and `--build-script` | [task-04-local-image-cache.md](../specs/task-04-local-image-cache.md) | REQ-04 |
| [ ] 05 | `--profile` stored outside the sandbox | [task-05-profiles.md](../specs/task-05-profiles.md) | REQ-05 |
| [ ] 06 | CI-built flavor images | [task-06-flavor-images.md](../specs/task-06-flavor-images.md) | REQ-06 |
| [ ] 07 | Copy-only clipboard bridge | [task-07-clipboard-bridge.md](../specs/task-07-clipboard-bridge.md) | REQ-07 |

## Dependency Order

```
01 ─┬─ 02
    ├─ 03 ── 06
    ├─ 04
    ├─ 05
    └─ 07
```

Task 01 comes first: it adds the `--dry-run` harness the other tasks test
through. After that, 02, 03, 04, 05 and 07 are independent of each other and
can be done in any order or in parallel. 06 needs 03 because flavors are
defined as APK groups.

Where a task gets more useful once another is done (a profile using
`--apk-groups`, the cache also covering `--apk-groups`), the spec says so, but
it does not depend on it.
