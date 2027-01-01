#!/bin/bash
# Tests bin/claude's argument handling through --dry-run; needs no podman.
set -euo pipefail

WRAPPER="$(cd "$(dirname "$0")/.." && pwd)/bin/claude"
PASS=0
FAIL=0

# A podman that records being called: --dry-run must never reach it.
STUB_DIR=$(mktemp -d)
trap 'rm -rf "$STUB_DIR"' EXIT
export PODMAN_CALLED="$STUB_DIR/called"
cat >"$STUB_DIR/podman" <<'STUB'
#!/bin/bash
echo "podman $*" >>"$PODMAN_CALLED"
exit 1
STUB
chmod +x "$STUB_DIR/podman"
# Provide a uuidgen stub if the host doesn't have one (e.g. Alpine)
if ! command -v uuidgen >/dev/null 2>&1; then
	cat >"$STUB_DIR/uuidgen" <<'STUB'
#!/bin/bash
printf '%08x-%04x-%04x-%04x-%012x\n' $RANDOM $RANDOM $RANDOM $RANDOM $RANDOM
STUB
	chmod +x "$STUB_DIR/uuidgen"
fi
export PATH="$STUB_DIR:$PATH"

run_test() {
	local name="$1"
	shift
	printf "TEST: %s ... " "$name"
	if "$@"; then
		echo "PASS"
		PASS=$((PASS + 1))
	else
		echo "FAIL"
		FAIL=$((FAIL + 1))
	fi
}

# Print the dry-run output with the shell quoting removed. Fails if the
# wrapper fails or calls podman.
dry_run() {
	local output
	rm -f "$PODMAN_CALLED"
	output=$("$WRAPPER" "$@") || return 1
	[ ! -e "$PODMAN_CALLED" ] || return 1
	echo "${output//\\/}"
}

# The container name has a random suffix, so match it with a pattern
NAME_RE='claudecode-[0-9a-f]{8}'

# 1. Defaults
test_defaults() {
	local output
	output=$(dry_run --dry-run) || return 1
	[ "$(echo "$output" | wc -l)" -eq 2 ] &&
		echo "$output" | sed -n 1p | grep -qE '^podman run .* ghcr\.io/[^ ]+/claude-code:latest $' &&
		echo "$output" | sed -n 2p | grep -qE "^podman container attach $NAME_RE \$"
}
run_test "Default image is run and attached" \
	test_defaults

# 2. Image selection: the last of --image and --local wins
test_image() {
	local expected="$1" output
	shift
	output=$(dry_run "$@") || return 1
	echo "$output" | grep -qE "^podman run .* $expected \$"
}
run_test "--image sets the image" \
	test_image foo/bar:1 --image foo/bar:1 --dry-run
run_test "--image after --local wins" \
	test_image foo/bar:1 --local --image foo/bar:1 --dry-run
run_test "--local after --image wins" \
	test_image localhost/claude-code:latest --image foo/bar:1 --local --dry-run
run_test "--dry-run works before other options" \
	test_image foo/bar:1 --dry-run --image foo/bar:1

# 3. Arguments after the options go to claude
run_test "Remaining arguments are passed to claude" \
	test_image "foo/bar:1 -p hello" --dry-run --image foo/bar:1 -p hello

# 4. Network is created if missing, then joined
test_network() {
	local output
	output=$(dry_run --network n --dry-run) || return 1
	echo "$output" | sed -n 1p | grep -qE '^podman network create .*n +# if missing$' &&
		echo "$output" | sed -n 2p | grep -qE '^podman run .* --network n '
}
run_test "--network creates and joins the network" \
	test_network

# 5. Packages are installed as root
test_apk() {
	local output
	output=$(dry_run --apk-packages a,b --dry-run) || return 1
	echo "$output" | sed -n 2p |
		grep -qE "^podman exec --user root:root $NAME_RE .*apk add a b \$"
}
run_test "--apk-packages installs the packages" \
	test_apk

# 6. Init scripts are copied and run in the order given
test_init_scripts() {
	local output expected
	output=$(dry_run --init-script x.sh --init-script y.sh --dry-run) || return 1
	expected="podman cp x.sh NAME:/root/init-0.sh
podman exec --user root:root NAME bash /root/init-0.sh
podman cp y.sh NAME:/root/init-1.sh
podman exec --user root:root NAME bash /root/init-1.sh"
	[ "$(echo "$output" | sed -n 2,5p | sed -E "s/$NAME_RE/NAME/; s/ \$//")" = "$expected" ]
}
run_test "--init-script copies and runs each script in order" \
	test_init_scripts

# 7. --init-env names the variable but never prints its value
test_init_env() {
	local output
	output=$(MY_SECRET=hunter2 dry_run --init-script x.sh --init-env MY_SECRET --dry-run) || return 1
	echo "$output" | grep -q -- ' -e MY_SECRET ' &&
		! echo "$output" | grep -q hunter2
}
run_test "--init-env does not print values" \
	test_init_env

# 8. A setup error fails the dry run without calling podman
test_init_env_unset() {
	rm -f "$PODMAN_CALLED"
	! env -u MY_SECRET "$WRAPPER" --init-script x.sh --init-env MY_SECRET --dry-run >/dev/null 2>&1 &&
		[ ! -e "$PODMAN_CALLED" ]
}
run_test "Unset --init-env variable fails" \
	test_init_env_unset

# 9. Without --dry-run, podman really is called
test_real_run() {
	rm -f "$PODMAN_CALLED"
	! "$WRAPPER" --image foo/bar:1 >/dev/null 2>&1 &&
		grep -q '^podman run .* foo/bar:1$' "$PODMAN_CALLED"
}
run_test "Without --dry-run podman is called" \
	test_real_run

# 10. Git identity
# Run a command with a host git config holding the given name and email
with_git_user() {
	local home="$STUB_DIR/home"
	rm -rf "$home"
	mkdir "$home"
	[ -z "$1" ] || HOME="$home" git config --file "$home/.gitconfig" user.name "$1"
	[ -z "$2" ] || HOME="$home" git config --file "$home/.gitconfig" user.email "$2"
	shift 2
	env -u GIT_CONFIG_GLOBAL HOME="$home" "$@"
}

test_git_identity_order() {
	local output
	rm -f "$PODMAN_CALLED"
	output=$(with_git_user "Jane Doe" jane@example.com "$WRAPPER" --git-identity \
		--init-script x.sh --apk-packages git --dry-run) || return 1
	[ ! -e "$PODMAN_CALLED" ] &&
		echo "$output" | sed -n 2p | grep -q 'apk' &&
		echo "$output" | sed -n 3p | grep -q '^podman exec --user claude -e GIT_IDENTITY_NAME -e GIT_IDENTITY_EMAIL ' &&
		echo "$output" | sed -n 4p | grep -q '^podman cp x.sh ' &&
		! echo "$output" | grep -qE 'Jane|jane@'
}
run_test "--git-identity runs after packages and before init scripts" \
	test_git_identity_order

test_git_identity_missing() {
	local output
	! output=$(with_git_user "$1" "$2" "$WRAPPER" --git-identity --dry-run 2>&1) &&
		echo "$output" | grep -q "$3" &&
		! echo "$output" | grep -q '^podman'
}
run_test "--git-identity fails without user.name" \
	test_git_identity_missing "" jane@example.com user.name
run_test "--git-identity fails without user.email" \
	test_git_identity_missing "Jane Doe" "" user.email

# Act as the container: a podman that runs the identity script, writing to
# $GITCONFIG instead of the container's file, and accepts everything else.
test_git_identity_written() {
	local name="$1" expected="$2" dir="$STUB_DIR/exec"
	shift 2
	mkdir -p "$dir"
	export GITCONFIG="$dir/gitconfig"
	printf '[core]\n\tpager = cat' >"$GITCONFIG"
	cat >"$dir/podman" <<'STUB'
#!/bin/bash
[ "$1 $2 $3" = "exec --user claude" ] || exit 0
while [ "$1" != bash ]; do shift; done
[ "${*: -1}" = /home/claude/.gitconfig ] || exit 1
exec "${@:1:$#-1}" "$GITCONFIG"
STUB
	chmod +x "$dir/podman"
	with_git_user "$name" jane@example.com env PATH="$dir:$PATH" \
		"$WRAPPER" --git-identity "$@" || return 1
	[ "$(git config --file "$GITCONFIG" user.name)" = "$expected" ] &&
		[ "$(git config --file "$GITCONFIG" user.email)" = jane@example.com ] &&
		[ "$(git config --file "$GITCONFIG" core.pager)" = cat ]
}
run_test "--git-identity marks the name" \
	test_git_identity_written "Jane Doe" "Jane Doe (Claude)"
run_test "--git-identity keeps special characters" \
	test_git_identity_written "Zoë \"Z\" O'Neil \\ #1; & \$HOME" "Zoë \"Z\" O'Neil \\ #1; & \$HOME (Claude)"
run_test "--git-identity-suffix replaces the suffix" \
	test_git_identity_written "Jane Doe" "Jane Doe [bot]" --git-identity-suffix " [bot]"
run_test "Empty --git-identity-suffix adds nothing" \
	test_git_identity_written "Jane Doe" "Jane Doe" --git-identity-suffix ""

# 11. APK groups
test_list_apk_groups() {
	local output
	output=$("$WRAPPER" --list-apk-groups) || return 1
	echo "$output" | grep -q '^go: go$' &&
		echo "$output" | grep -q '^shell-lint: shellcheck$' &&
		echo "$output" | grep -q '^dns: bind-tools$' &&
		echo "$output" | grep -q '^github: github-cli$' &&
		# Order is stable
		[ "$(echo "$output" | head -1 | cut -d: -f1)" = "shell-tools" ]
}
run_test "--list-apk-groups prints all groups in order" \
	test_list_apk_groups

test_apk_groups() {
	local output
	output=$(dry_run --apk-groups go,bats --apk-packages jq --dry-run) || return 1
	local apk_line
	apk_line=$(echo "$output" | sed -n 2p)
	# All packages present, deduplicated and sorted
	echo "$apk_line" | grep -q 'apk add' &&
		echo "$apk_line" | grep -q ' go ' &&
		echo "$apk_line" | grep -q ' bats ' &&
		echo "$apk_line" | grep -q ' bats-assert ' &&
		echo "$apk_line" | grep -q ' jq'
}
run_test "--apk-groups expands and merges with --apk-packages" \
	test_apk_groups

test_apk_groups_dedup() {
	local output apk_line
	output=$(dry_run --apk-groups go --apk-packages go --dry-run) || return 1
	apk_line=$(echo "$output" | sed -n 2p)
	# "go" appears exactly once
	[ "$(echo "$apk_line" | grep -o ' go ' | wc -l)" -eq 1 ]
}
run_test "--apk-groups deduplicates with --apk-packages" \
	test_apk_groups_dedup

test_apk_groups_unknown() {
	local output
	! output=$("$WRAPPER" --apk-groups nope --dry-run 2>&1) &&
		echo "$output" | grep -q "Unknown APK group 'nope'" &&
		echo "$output" | grep -q 'go' &&
		! echo "$output" | grep -q '^podman run'
}
run_test "Unknown APK group aborts with list" \
	test_apk_groups_unknown

test_apk_packages_repeatable() {
	local output apk_line
	output=$(dry_run --apk-packages a --apk-packages b,c --dry-run) || return 1
	apk_line=$(echo "$output" | sed -n 2p)
	echo "$apk_line" | grep -q ' a ' &&
		echo "$apk_line" | grep -q ' b ' &&
		echo "$apk_line" | grep -q ' c'
}
run_test "--apk-packages is repeatable" \
	test_apk_packages_repeatable

# 12. Profiles
PROFILE_DIR="$STUB_DIR/config/claude-podman/profiles"
mkdir -p "$PROFILE_DIR"
export XDG_CONFIG_HOME="$STUB_DIR/config"

test_profile_basic() {
	cat >"$PROFILE_DIR/test-basic" <<-EOF
	# A test profile
	--network n
	--apk-groups go
	--git-identity
	EOF
	local output
	rm -f "$PODMAN_CALLED"
	output=$(with_git_user "Jane Doe" jane@example.com "$WRAPPER" --profile test-basic --dry-run) || return 1
	[ ! -e "$PODMAN_CALLED" ] || return 1
	echo "$output" | grep -qE '^podman run .* --network n ' &&
		echo "$output" | grep -q 'apk.*add.*go'
}
run_test "--profile loads options from file" \
	test_profile_basic

test_profile_cli_overrides() {
	cat >"$PROFILE_DIR/test-override" <<-EOF
	--network from-profile
	EOF
	local output
	output=$(dry_run --profile test-override --network from-cli --dry-run) || return 1
	echo "$output" | grep -qE '^podman run .* --network from-cli ' &&
		! echo "$output" | grep -q 'from-profile'
}
run_test "--profile options are overridden by command line" \
	test_profile_cli_overrides

test_profile_tilde() {
	# ~/ at the start of a value expands to $HOME/
	cat >"$PROFILE_DIR/test-tilde" <<-EOF
	--chdir ~/some/dir
	EOF
	local output
	output=$(dry_run --profile test-tilde --dry-run 2>&1) || true
	# Even if the dir doesn't exist, the expansion should have happened
	echo "$output" | grep -q "$HOME/some/dir" ||
		# chdir may fail, but the error message should show the expanded path
		echo "$output" 2>&1 | grep -q "$HOME/some/dir"
}
run_test "--profile expands ~/ in values" \
	test_profile_tilde

test_profile_invalid_name() {
	! "$WRAPPER" --profile ../evil --dry-run >/dev/null 2>&1
}
run_test "--profile rejects path traversal" \
	test_profile_invalid_name

test_profile_dotname() {
	! "$WRAPPER" --profile .hidden --dry-run >/dev/null 2>&1
}
run_test "--profile rejects names starting with ." \
	test_profile_dotname

test_profile_world_writable() {
	cat >"$PROFILE_DIR/test-writable" <<-EOF
	--network n
	EOF
	chmod 666 "$PROFILE_DIR/test-writable"
	! "$WRAPPER" --profile test-writable --dry-run >/dev/null 2>&1
}
run_test "--profile rejects world-writable file" \
	test_profile_world_writable

test_profile_in_pwd() {
	# Symlink from profiles dir into PWD
	local target="$STUB_DIR/in-pwd-profile"
	echo "--network n" >"$target"
	ln -sf "$target" "$PROFILE_DIR/test-in-pwd"
	# If the profile resolves inside the working directory it must be refused
	# We simulate by making the target be inside STUB_DIR and running from STUB_DIR
	! (cd "$STUB_DIR" && "$WRAPPER" --profile test-in-pwd --dry-run) >/dev/null 2>&1
}
run_test "--profile rejects file inside PWD" \
	test_profile_in_pwd

test_list_profiles() {
	local output
	output=$("$WRAPPER" --list-profiles) || return 1
	echo "$output" | grep -q 'test-basic'
}
run_test "--list-profiles lists profiles" \
	test_list_profiles

# 13. --chdir
test_chdir() {
	local output
	output=$(dry_run --chdir /tmp --dry-run) || return 1
	echo "$output" | grep -qE '^podman run .* -v /tmp:/tmp -w /tmp '
}
run_test "--chdir changes the mounted directory" \
	test_chdir

# Summary
echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
