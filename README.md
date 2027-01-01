claude-podman
====

Claude for the security-conscious: run [claude-code, the claude cli tool](https://docs.anthropic.com/en/docs/agents-and-tools/claude-code/overview), in a rootless [podman](https://podman.io/) container.

Installation
----

First, download and install podman. Then install the script with curl. Set
`REPO` to match your fork (e.g. `?????/claude-podman`):

```sh
REPO=evancarroll/claude-podman
curl --proto '=https' --tlsv1.2 -sSf \
  "https://raw.githubusercontent.com/$REPO/refs/heads/main/bin/claude" |
  sed "s|^REPO_NAME=.*|REPO_NAME=$REPO|" |
  sudo tee /usr/local/bin/claude-podman > /dev/null
sudo chmod a+x /usr/local/bin/claude-podman
```

Now you can just run `claude-podman`.

Benefits
----

This provides the following benefits:

* Claude only gets file access to
	* Files in the present working directory
	* `$HOME/.claude.json`
	* `$HOME/.claude`
* Claude can only execute the files that exist in the image.

This image runs in rootless podman, and even inside rootless podman it runs as
a non-root user inside the container. Claude code is maximally locked down and
can't even update itself!

Customizing the runtime
----

Need to add packages to the container, or run an init script? no problem

```
--apk-packages foo,bar,baz # adds packages foo, bar, baz, with apk
--init-script  ./foobar.sh # copies foobar.sh into the container and executes it as root
```

`--init-script` can be repeated: the scripts run in the order given, and the
session doesn't start if any of them fails. Both `--apk-packages` and
`--apk-groups` can be repeated too; each use adds to the list.

Instead of listing individual packages, you can install a whole toolchain by
purpose with `--apk-groups`:

```sh
claude-podman --apk-groups go,shell-lint
```

Run `claude-podman --list-apk-groups` to see all available groups and their
packages.

For example, let's say you're using kubernetes and you do want claude to be able to troubleshoot it.

```sh
claude-podman \
	--apk-packages kubectl \
	--podman-arg "-v $HOME/.kube/config:/home/claude/.kube/config"
```

To let Claude commit under your name, add `--git-identity`. It takes `user.name`
and `user.email` from your global git config and marks the name, e.g.
`Jane Doe (Claude)`. The image has no `git`, so add that too:

```sh
claude-podman --apk-packages git --git-identity
```

`--git-identity-suffix TEXT` replaces the ` (Claude)` part; `""` leaves your name as
it is. Nothing else in your git config is copied.

Profiles
----

A profile saves a set of options so you don't repeat them. Profiles live in
`~/.config/claude-podman/profiles/` (or `$XDG_CONFIG_HOME/claude-podman/profiles/`).

```sh
claude-podman --profile myproject
```

A profile is a plain text file, one option per line:

```
# ~/.config/claude-podman/profiles/myproject
--chdir ~/source/myproject
--apk-groups go,shell-lint
--git-identity
--network myproject-net
--dns 1.1.1.1
--podman-arg -v ~/source/myproject/.workdir:/home/claude/workdir
```

Blank lines and `#` comments are ignored. A leading `~/` in a value expands to
`$HOME/`. Relative paths for `--init-script` resolve against the profile's
directory.

Command-line options come after profile options, so they can add to or override
them. For example, `--profile myproject --network other-net` uses `other-net`.

`--chdir DIR` changes to DIR before anything else, so it becomes the mounted
working directory.

Run `claude-podman --list-profiles` to see the available profiles.

**Why profiles don't live in the project directory:** the container can write
to the working directory, so a config file there would let one session give the
next one more access. Profiles must live outside every path the container can
write (`$PWD`, `~/.claude`, `~/.claude.json`). The wrapper refuses to load a
profile that resolves inside any of them, and also refuses profiles that are
not owned by you or are group/world-writable.

To run another image, such as one you built on top of this one, name it with
`--image`:

```sh
claude-podman --image localhost/my-claude:latest
```

To see what the wrapper would do, add `--dry-run`: it prints the podman commands
instead of running them.

Surviving a wifi switch
----

Podman copies the host's resolvers into the container when it starts and never
refreshes them. Switch wifi mid-session and the container keeps querying DNS
servers that are no longer reachable, so lookups stall on timeouts until the
container is recreated. `--dns` pins resolution to servers of your choosing
instead, which is enough to keep a long session alive across the switch:

```sh
claude-podman --dns 1.1.1.1,1.0.0.1
```

The list is comma or space separated and replaces the host-derived servers
entirely.

A public resolver alone is not always enough: some networks drop or hijack
outbound port 53 to anything but their own server, and a captive portal blocks
everything until you log in. Listing a resolver from each network you use
covers that — whichever one is reachable answers:

```sh
claude-podman --dns 1.1.1.1,10.20.30.40
```

Things worth knowing before picking them:

* **The image is Alpine, so listed servers are queried in parallel.** musl's
  resolver sends the query to every `nameserver` at once and takes the first
  conclusive answer, rather than falling through one at a time the way glibc
  does. An unreachable server therefore costs nothing but a stray packet, and
  the order in the list carries no meaning.
* **Which means the servers must agree on their answers.** With parallel
  queries there is no "local first, public as fallback" — the reply that wins
  is whichever arrives first. Do not mix resolvers with different views of the
  same name, e.g. a split-horizon corporate server that resolves internal
  hostnames. Internal names are not reliably resolvable this way at all: a
  public resolver answering `NXDOMAIN` first is a conclusive answer.
* **Three is the ceiling.** musl reads at most three `nameserver` lines;
  anything beyond that is ignored.
* **Not everything in the container goes through musl.** The claude binary
  bundles c-ares, which does walk the list sequentially with its own timeout.
  If a dead server makes lookups sluggish, bound the wait with
  `--podman-arg "--dns-option=timeout:1" --podman-arg "--dns-option=attempts:1"`.

To apply the same servers to every container without passing the flag, set them
in `~/.config/containers/containers.conf` instead:

```toml
[containers]
dns_servers = ["1.1.1.1", "1.0.0.1"]
```

`--dns` composes with `--network`. On a network the wrapper created, the container
queries these servers directly. On a dns-enabled network you created yourself, its
`resolv.conf` points only at aardvark-dns, and these servers become its upstream,
so resolving other containers by name keeps working.

Sharing a network with another container
----

By default the container uses podman's rootless network and can't reach other
containers. Use `--network NAME` to join a dedicated, user-defined podman network.

If the network doesn't exist, the wrapper creates it with podman's built-in DNS
disabled, because that DNS gets in the way on on-prem networks that block DNS.
Containers on such a network reach each other by IP address, not by name.

To reach containers by name, create the network yourself first. Podman enables DNS
by default, and the wrapper joins an existing network as it is:

```sh
# Create a network with podman's DNS
podman network create claude-net

# Start the service Claude should reach, on a shared network
podman run -d --name myservice --network claude-net some/image

# Run Claude on the same network
claude-podman --network claude-net
```

Inside the container, Claude can now reach the service at `http://myservice:<port>`.
