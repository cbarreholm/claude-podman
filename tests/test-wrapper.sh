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

# Summary
echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
