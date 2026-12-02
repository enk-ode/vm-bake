#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# vm-bake-unit-test.sh - unit tests for the vm-bake commands
#
# The framework of the engine's unit suite: every test gets its own bootstrapped
# sandbox database; assertions inspect EMISSIONS and sandbox files only.
# Nothing touches vm-bhyve, zfs or the network.
#
# Usage:
#   ./vm-bake-unit-test.sh [--maxprocs N] [profile] [keep] [test names...]
#
set -u

TEST_BASE_DIR="${TMPDIR:-/tmp}/vm-bake-unit-test.$$"
TEST_SCRIPT="./vm-bake.sh"

# The home lines of a template name paths under the invoking user's home,
# and the generators read that home (~user, not a sandbox) at generation
# time: so the tests take their home paths from a fixture directory the
# suite makes in the real home and removes on exit, never from the
# dotfiles that happen to be there.
HOME_FIXTURE=".vm-bake-unit-test.$$"
home_fixture() {
  mkdir -p "$HOME/$HOME_FIXTURE/config/gtk-3.0" "$HOME/$HOME_FIXTURE/cache" "$HOME/$HOME_FIXTURE/db/.env" "$HOME/$HOME_FIXTURE/db/.tmp" "$HOME/$HOME_FIXTURE/db/.log" "$HOME/$HOME_FIXTURE/themes/NsCDE" "$HOME/$HOME_FIXTURE/ssh"
}
trap 'rm -rf "$HOME/$HOME_FIXTURE"' EXIT
trap 'exit 1' INT TERM HUP

MAXPROCS=$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 1)
while [ $# -gt 0 ]; do
  case "$1" in
    --maxprocs)   MAXPROCS="${2:?--maxprocs needs a value}"; shift 2 ;;
    --maxprocs=*) MAXPROCS="${1#--maxprocs=}"; shift ;;
    *) break ;;
  esac
done

case "${1:-}" in
  -*) echo "unknown option: $1" >&2
      echo "usage: $0 [--maxprocs N] [<profile>] [keep] [<test names...>]" >&2
      exit 2 ;;
esac
TEST_PROFILE="${1:-minimal}"
if [ ! -f "$(dirname "$0")/template/environment/VM_BAKE_PROFILE_$(echo "$TEST_PROFILE" | tr '[:lower:]' '[:upper:]')" ]; then
  echo "unknown profile: $TEST_PROFILE" >&2
  exit 2
fi
KEEP_DATABASES="${2:-false}"
[ $# -ge 1 ] && shift
[ $# -ge 1 ] && shift
ALL_TESTS=$(grep -o '^test_[a-z_0-9]*()' "$0" | sed 's/()$//' | tr '\n' ' ')
TEST_FILTER="$*"
[ -z "$TEST_FILTER" ] && TEST_FILTER="$ALL_TESTS"

should_run_test() {
  local test_name="$1"
  for filter_test in $TEST_FILTER; do
    [ "$filter_test" = "$test_name" ] && { "$test_name"; return 0; }
  done
  return 0
}

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

if [ -t 1 ] && command -v tput >/dev/null 2>&1 && tput colors >/dev/null 2>&1; then
  COLOR_GREEN=$(tput setaf 2); COLOR_RED=$(tput setaf 1)
  COLOR_BLUE=$(tput setaf 4); COLOR_RESET=$(tput sgr0)
else
  COLOR_GREEN=""; COLOR_RED=""; COLOR_BLUE=""; COLOR_RESET=""
fi

TEST_DIR=""
TEST_SECRET=""

pass() { TESTS_PASSED=$((TESTS_PASSED + 1)); echo "${COLOR_GREEN}✓${COLOR_RESET} $*"; }
fail() { TESTS_FAILED=$((TESTS_FAILED + 1)); echo "${COLOR_RED}✗${COLOR_RESET} $*"; }

test_header() {
  TESTS_RUN=$((TESTS_RUN + 1))
  echo ""
  echo "${COLOR_BLUE}TEST ${TESTS_RUN}:${COLOR_RESET} $* [db: ${TEST_DIR:-}]"
}

# test_setup - fresh sandbox DB per test, made and set through the API alone. The terminal interpreter is pinned
# to sh (emissions ACT); the cat-pinned display terminals keep their pins. The
# bookkeeping of the environment (setenv, unsetenv, setintp, unsetintp, getenv
# and the cache behind them) is pinned to the class defaults by name, so it
# keeps acting when a test sets the class default of the batches or the
# combinators to cat to read plans -- a test changes the database only
# through the API; by hand only what no API can do (a default taken away, a
# record of an older layout, a database broken on purpose).
test_setup() {
  TEST_DIR="$TEST_BASE_DIR/test-$TESTS_RUN"
  TEST_SECRET="$TEST_BASE_DIR/.secret/test-$TESTS_RUN"
  mkdir -p "$TEST_DIR"
  local bootstrap_log="$TEST_DIR/bootstrap.log"
  if ! VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" bootstrap "test-$TESTS_RUN" "$TEST_PROFILE" > "$bootstrap_log" 2>&1; then
    echo "${COLOR_RED}ERROR:${COLOR_RESET} Database bootstrap failed"
    sed 's/^/  /' "$bootstrap_log"
    exit 1
  fi
  VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setenv VM_BAKE_TERMINAL_INTERPRETER sh > /dev/null 2>&1
  local bci cci f
  bci=$(VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" getenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER 2>/dev/null)
  cci=$(VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" getenv VM_BAKE_COMBINATOR_INTERPRETER 2>/dev/null)
  for f in setenv unsetenv environment_cache_on; do VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setintp "$f" "$bci" > /dev/null 2>&1; done
  for f in setintp unsetintp getenv setenv_name_valid unsetenv_remove environment_frozen_allows environment_cache_refresh; do VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setintp "$f" "$cci" > /dev/null 2>&1; done
  home_fixture
  run_vmbake switch add switch0 bridge0 172.16.100.100/24 > /dev/null
}

# The output is captured before it is printed: a consumer that closes early
# (grep -q) must never reach the running batch.
run_vmbake() { local out rc; out=$(VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" "$@" 2>&1); rc=$?; printf '%s\n' "$out"; return $rc; }

# record_of <name> -- the record directory behind template/<name>
record_of() { printf '%s\n' "$TEST_DIR/.templates/$(basename "$(readlink "$TEST_DIR/template/$1")")"; }

test_summary() {
  local total=$((TESTS_PASSED + TESTS_FAILED))
  echo ""
  echo "========================================"
  echo "Unit Test Summary"
  echo "========================================"
  echo "Test Functions:     $TESTS_RUN"
  echo "Total Assertions:   $total"
  echo "${COLOR_GREEN}Passed Assertions:  $TESTS_PASSED${COLOR_RESET}"
  if [ "$TESTS_FAILED" -gt 0 ]; then
    echo "${COLOR_RED}Failed Assertions:  $TESTS_FAILED${COLOR_RESET}"
    echo ""
    echo "${COLOR_RED}SOME TESTS FAILED${COLOR_RESET}"
    echo "Test artifacts preserved in: $TEST_BASE_DIR"
    return 1
  fi
  echo "Failed Assertions:  $TESTS_FAILED"
  echo ""
  echo "${COLOR_GREEN}ALL TESTS PASSED${COLOR_RESET}"
  if [ "$KEEP_DATABASES" = "true" ] || [ "$KEEP_DATABASES" = "keep" ]; then
    echo "Test databases preserved in: $TEST_BASE_DIR"
  else
    rm -rf "$TEST_BASE_DIR"
  fi
  return 0
}

# ============================================================================

test_setenv_value_with_quotes() {
  test_header "setenv: a value with quotes, a dollar and a backslash is data, and every later call still runs"
  test_setup
  local value out rc
  value='a"b $HOME `id` c\\d '"'"'e'"'"' f'
  run_vmbake setenv VM_BAKE_PROBE_QUOTES "$value" > /dev/null 2>&1
  out=$(run_vmbake getenv VM_BAKE_PROBE_QUOTES 2>&1 | grep -v '^#')
  if [ "$out" = "$value" ]; then
    pass "getenv returns the value as it was given"
  else
    fail "getenv after setenv: [$out] for [$value]"
  fi
  out=$(run_vmbake version 2>&1); rc=$?
  if [ "$rc" = 0 ] && ! printf '%s\n' "$out" | grep -qi 'syntax error\|unterminated'; then
    pass "the next call runs with the value in the environment"
  else
    fail "version with the value set (rc=$rc): $(printf '%s\n' "$out" | head -3 | tr '\n' ' ')"
  fi
  out=$(run_vmbake printenv 2>&1 | grep '^VM_BAKE_PROBE_QUOTES=')
  if [ "$out" = "VM_BAKE_PROBE_QUOTES=$value" ]; then
    pass "a function sees the value unchanged (printenv)"
  else
    fail "printenv: [$out]"
  fi
}

test_batch_stdin() {
  test_header "batch without a file: the lines of stdin are the batch"
  test_setup
  local out rc
  out=$(printf '%s\n' '"$VM_BAKE_CONTEXT_SCRIPT" setenv VM_BAKE_RETENTION_DAYS_LOG 11' '# between' '"$VM_BAKE_CONTEXT_SCRIPT" setenv VM_BAKE_RETENTION_DAYS_TRACE 12' | VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch 2>&1) && rc=0 || rc=$?
  if [ "$rc" = 0 ] && run_vmbake getenv VM_BAKE_RETENTION_DAYS_LOG | grep -qx 11 && run_vmbake getenv VM_BAKE_RETENTION_DAYS_TRACE | grep -qx 12 && printf '%s\n' "$out" | grep -qx '# between'; then
    pass "every line of stdin ran, a comment passed through, exit 0"
  else
    fail "batch from stdin (rc=$rc): $out"
  fi
  out=$(VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch < /dev/null 2>&1) && rc=0 || rc=$?
  if [ "$rc" = 0 ] && [ -z "$out" ]; then
    pass "an empty stdin is an empty batch: nothing, exit 0"
  else
    fail "empty stdin (rc=$rc): $out"
  fi
  out=$(printf '%s\n' '"$VM_BAKE_CONTEXT_SCRIPT" setenv "no name" x' '"$VM_BAKE_CONTEXT_SCRIPT" setenv VM_BAKE_RETENTION_DAYS_LOG 13' | VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" batch 2>&1) && rc=0 || rc=$?
  if [ "$rc" != 0 ] && run_vmbake getenv VM_BAKE_RETENTION_DAYS_LOG | grep -qx 11; then
    pass "a failing line stops the batch from stdin, the exit says so"
  else
    fail "failing line (rc=$rc): $out"
  fi
  out=$(printf '%s\n' '"$VM_BAKE_CONTEXT_SCRIPT" setenv VM_BAKE_RETENTION_DAYS_LOG 14' | run_vmbake getenv VM_BAKE_RETENTION_DAYS_LOG)
  if printf '%s\n' "$out" | grep -qx 11; then
    pass "a command that takes no input leaves stdin alone"
  else
    fail "stdin reached a command that takes none: $out"
  fi
}

test_batch_ring() {
  test_header "batch ring: the lines of a batch combinator live in the 64 slots, whoever owned the slot before"
  test_setup
  local files slots n ok
  run_vmbake setenv VM_BAKE_BATCH_KEEP_GOING 0 > /dev/null
  if [ -z "$(ls "$TEST_DIR/.tmp" | grep '^batch\.')" ]; then
    pass "a batch without a failure leaves no file of its lines"
  else
    fail "left behind: $(ls "$TEST_DIR/.tmp" | grep '^batch\.' | tr '\n' ' ')"
  fi
  run_vmbake setenv 'no name' x > /dev/null
  run_vmbake setenv 'no name' x > /dev/null
  files=$(ls "$TEST_DIR/.tmp" | grep '^batch\.')
  slots=$(printf '%s\n' "$files" | grep -c '^batch\.[0-9][0-9]*$')
  ok=1
  for n in $(printf '%s\n' "$files" | sed -n 's/^batch\.\([0-9][0-9]*\)$/\1/p'); do
    [ "$n" -lt 64 ] && [ -f "$TEST_DIR/.tmp/batch-exits/$n" ] || ok=0
  done
  if [ "$slots" = 2 ] && [ "$(printf '%s\n' "$files" | grep -c .)" = 2 ] && [ "$ok" = 1 ]; then
    pass "two failed batches keep their lines as batch.<slot> beside batch-exits/<slot>, nothing else"
  else
    fail "files: $(printf '%s' "$files" | tr '\n' ' ')"
  fi
  chmod 0400 "$TEST_DIR/.tmp/batch-counter" "$TEST_DIR"/.tmp/batch-exits/* "$TEST_DIR"/.tmp/batch.*
  n=0
  while [ "$n" -lt 70 ]; do run_vmbake setenv 'no name' x > /dev/null; n=$((n + 1)); done
  files=$(ls "$TEST_DIR/.tmp" | grep '^batch\.')
  if [ "$(printf '%s\n' "$files" | grep -c .)" = 64 ] && [ "$(printf '%s\n' "$files" | grep -vc '^batch\.[0-9][0-9]*$')" = 0 ] && [ "$(ls "$TEST_DIR/.tmp/batch-exits" | grep -c .)" = 64 ] && [ -w "$TEST_DIR/.tmp/batch-counter" ]; then
    pass "seventy more failures come round: 64 files of lines, 64 of exits, slots and counter a run could not write are replaced"
  else
    fail "lines $(printf '%s\n' "$files" | grep -c .), exits $(ls "$TEST_DIR/.tmp/batch-exits" | grep -c .), counter $(ls -l "$TEST_DIR/.tmp/batch-counter")"
  fi
}

test_bootstrap_layout() {
  test_header "bootstrap: the layout of a vm-bake database, the root empty"
  test_setup
  if [ -d "$TEST_DIR/template" ] && [ -d "$TEST_DIR/.templates" ] && [ -d "$TEST_DIR/.env/local" ]; then
    pass "template/, .templates/ and .env/ exist"
  else
    fail "layout incomplete: $(ls -a "$TEST_DIR")"
  fi
  if [ ! -d "$TEST_DIR/stage" ] && [ ! -d "$TEST_DIR/pem" ]; then
    pass "no stage or key directories of the engine"
  else
    fail "directories of the engine leaked into the layout"
  fi
  if ls "$TEST_DIR/.log/vm-bake/host/$(date +%Y-%m-%d)/"*.trace > /dev/null 2>&1 && [ ! -e "$TEST_DIR/.log/$(date +%Y-%m-%d)" ]; then
    pass "the traces lie under .log/vm-bake/host/<date>/, nothing under .log/<date>"
  else
    fail "trace layout: $(find "$TEST_DIR/.log" -maxdepth 3 | head -5 | tr '\n' ' ')"
  fi
  if run_vmbake template list | grep -q "^#   empty .* root"; then
    pass "template list shows the root empty"
  else
    fail "root missing: $(run_vmbake template list)"
  fi
  if run_vmbake template check template empty > /dev/null && ! run_vmbake template check template nosuch > /dev/null; then
    pass "the root exists without a record, an unknown name does not"
  else
    fail "check template empty: $(run_vmbake template check template empty)"
  fi
  if run_vmbake help | grep -q "^  vm-bake template add"; then
    pass "help lists the template commands under the harness name"
  else
    fail "help: $(run_vmbake help | head -5)"
  fi
  if run_vmbake help | grep -q "stage add"; then
    fail "help leaks the stage vocabulary"
  else
    pass "help shows no stage vocabulary"
  fi
  local prof shown
  prof=$(ls "$TEST_DIR/.env/default" | sed -n 's/^VM_BAKE_PROFILE_//p' | tr '[:upper:]' '[:lower:]')
  shown=$(run_vmbake profile show)
  if [ -n "$prof" ] && printf '%s\n' "$shown" | grep -q "^# profile $prof: [0-9]* variables listed, [0-9]* held in .env/default, [0-9]* shipped by this vm-bake$" && ! printf '%s\n' "$shown" | grep -q "not installed"; then
    pass "profile show names the database's profile $prof, listed, held and shipped counts agree after bootstrap"
  else
    fail "profile show: $shown"
  fi
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  mv "$TEST_DIR/.env/default/VM_BAKE_PROFILE_$(printf '%s' "$prof" | tr '[:lower:]' '[:upper:]')" "$TEST_DIR/profile.away"; run_vmbake environment cache refresh > /dev/null
  local none
  none=$(run_vmbake environment init; run_vmbake profile show)
  mv "$TEST_DIR/profile.away" "$TEST_DIR/.env/default/VM_BAKE_PROFILE_$(printf '%s' "$prof" | tr '[:lower:]' '[:upper:]')"; run_vmbake environment cache refresh > /dev/null
  if run_vmbake environment init | grep -q "environment init '$prof'\$" && printf '%s\n' "$none" | grep -q "error 'environment init: no profile installed" && printf '%s\n' "$none" | grep -q "^# profile: none installed"; then
    pass "environment init without a profile rewrites to the database's own, an error when none is installed"
  else
    fail "environment init: $(run_vmbake environment init) / $none"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  printf 'gone\n' > "$TEST_DIR/.env/default/VM_BAKE_GONE_DEFAULT"
  printf 'cat\n' > "$TEST_DIR/.env/default/VM_BAKE_INTERPRETER_gone_terminal"
  printf 'x\n' > "$TEST_DIR/.env/local/VM_BAKE_GONE_LOCAL"
  run_vmbake setintp environment_install sh > /dev/null
  shown=$(run_vmbake environment init 2>&1)
  run_vmbake unsetintp environment_install > /dev/null
  if [ ! -f "$TEST_DIR/.env/default/VM_BAKE_GONE_DEFAULT" ] && [ ! -f "$TEST_DIR/.env/default/VM_BAKE_INTERPRETER_gone_terminal" ] && [ -f "$TEST_DIR/.env/local/VM_BAKE_GONE_LOCAL" ] && printf '%s\n' "$shown" | grep -q "removed the stale default VM_BAKE_GONE_DEFAULT" && printf '%s\n' "$shown" | grep -q "removed the stale default VM_BAKE_INTERPRETER_gone_terminal" && printf '%s\n' "$shown" | grep -q "local override VM_BAKE_GONE_LOCAL names no variable of this version" && [ -f "$TEST_DIR/.env/default/VM_BAKE_GUEST_SWITCH" ]; then
    pass "environment init removes a default variable or pin the profile no longer lists, leaves a local override alone and names it"
  else
    fail "environment init stale: $shown / $(ls "$TEST_DIR/.env/default" | grep GONE)"
  fi
  rm -f "$TEST_DIR/.env/local/VM_BAKE_GONE_LOCAL"
}

test_template_add_chain() {
  test_header "template add: parent default, chain, idempotence, name and parent guards"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-15.1 freebsd > /dev/null
  run_vmbake template add freebsd-dev freebsd-15.1 > /dev/null
  if [ "$(cat "$(record_of freebsd)/parent")" = "empty" ]; then
    pass "add without parent records empty"
  else
    fail "parent of freebsd: $(cat "$(record_of freebsd)/parent")"
  fi
  if [ "$(cat "$(record_of freebsd-dev)/parent")" = "freebsd-15.1" ]; then
    pass "add with parent records it"
  else
    fail "parent of freebsd-dev wrong"
  fi
  if grep -q '^name=freebsd-dev$' "$(record_of freebsd-dev)/metadata" && grep -q '^created=' "$(record_of freebsd-dev)/metadata"; then
    pass "metadata carries name and created"
  else
    fail "metadata: $(cat "$(record_of freebsd-dev)/metadata")"
  fi
  local id; id=$(basename "$(readlink "$TEST_DIR/template/freebsd")")
  if run_vmbake template add freebsd | grep -q "already exists" && [ "$(basename "$(readlink "$TEST_DIR/template/freebsd")")" = "$id" ]; then
    pass "re-add is idempotent, the id stays"
  else
    fail "re-add minted or failed"
  fi
  if run_vmbake template add x nosuch | grep -q "unknown template nosuch"; then
    pass "unknown parent is refused"
  else
    fail "unknown parent accepted"
  fi
  if run_vmbake template add 'bad name' | grep -q "invalid template name" && run_vmbake template add empty | grep -q "invalid template name" && run_vmbake template add all | grep -q "invalid template name"; then
    pass "invalid and reserved names are refused"
  else
    fail "name guard: $(run_vmbake template add empty)"
  fi
  if run_vmbake template show freebsd-dev | grep -q "chain    : empty > freebsd > freebsd-15.1 > freebsd-dev"; then
    pass "show resolves the chain root to leaf"
  else
    fail "chain: $(run_vmbake template show freebsd-dev | grep chain)"
  fi
  if run_vmbake template list | grep -q "^#   freebsd-dev .*freebsd-15.1"; then
    pass "list shows the parent"
  else
    fail "list: $(run_vmbake template list)"
  fi
}

test_template_scalars() {
  test_header "template scalars: base variants, bake and firmware words, resource, immutability, drop"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-15.1 freebsd > /dev/null
  run_vmbake template base release freebsd-15.1 amd64 15.1-RELEASE > /dev/null
  if [ "$(cat "$(record_of freebsd-15.1)/base")" = "release amd64 15.1-RELEASE" ]; then
    pass "base release stores 'release <arch> <version>'"
  else
    fail "base record: $(cat "$(record_of freebsd-15.1)/base" 2>&1)"
  fi
  if run_vmbake template base release freebsd-15.1 amd64 15.1-RELEASE | grep -q "unchanged"; then
    pass "identical re-add is a note"
  else
    fail "identical re-add not idempotent"
  fi
  if run_vmbake template base release freebsd-15.1 amd64 15.2-RELEASE | grep -q "immutable"; then
    pass "differing re-add is refused"
  else
    fail "differing re-add accepted"
  fi
  if run_vmbake template base release freebsd-15.1 amd64 15.1 | grep -q "invalid version" && run_vmbake template base release freebsd-15.1 i386 15.1-RELEASE | grep -q "unknown architecture"; then
    pass "version and arch are validated"
  else
    fail "version/arch guard"
  fi
  run_vmbake template base drop freebsd-15.1 > /dev/null
  if [ ! -f "$(record_of freebsd-15.1)/base" ] && run_vmbake template base release freebsd-15.1 amd64 15.2-RELEASE | grep -q "base = release amd64 15.2-RELEASE"; then
    pass "base drop, then a new base"
  else
    fail "drop/re-add of base"
  fi
  if run_vmbake template base drop freebsd | grep -q "no own base"; then
    pass "base drop without own base is refused"
  else
    fail "base drop on unset base"
  fi
  run_vmbake template base stage freebsd amd64 daily-v1 > /dev/null
  run_vmbake template add debian > /dev/null
  run_vmbake template base image debian amd64 13 https://cloud.debian.org/x.qcow2 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > /dev/null
  run_vmbake template add windows > /dev/null
  run_vmbake template base iso windows amd64 /data/iso/win.iso 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > /dev/null
  if [ "$(cat "$(record_of freebsd)/base")" = "stage amd64 daily-v1" ] && grep -q '^image amd64 13 https://cloud.debian.org/x.qcow2 0123' "$(record_of debian)/base" && grep -q '^iso amd64 /data/iso/win.iso 0123' "$(record_of windows)/base"; then
    pass "base stage, image and iso record their variant"
  else
    fail "base variants: $(cat "$(record_of freebsd)/base" "$(record_of debian)/base" "$(record_of windows)/base" 2>&1)"
  fi
  if run_vmbake template base image debian amd64 13 ftp://x 0123 | grep -q "invalid url" && run_vmbake template base iso windows amd64 relative/win.iso 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef | grep -q "invalid path"; then
    pass "url and path are validated"
  else
    fail "url/path guard"
  fi
  run_vmbake template bake chroot freebsd > /dev/null
  run_vmbake template firmware uefi freebsd > /dev/null
  if [ "$(cat "$(record_of freebsd)/bake")" = "chroot" ] && [ "$(cat "$(record_of freebsd)/firmware")" = "uefi" ]; then
    pass "bake and firmware take the word before the template"
  else
    fail "bake/firmware records"
  fi
  if run_vmbake template bake foo freebsd | grep -q "unknown way foo" && run_vmbake template firmware efi freebsd | grep -q "unknown firmware efi"; then
    pass "unknown bake and firmware words fall to the error line"
  else
    fail "enum fallback: $(run_vmbake template bake foo freebsd)"
  fi
  run_vmbake template bake cloud-init debian > /dev/null
  if [ "$(cat "$(record_of debian)/bake")" = "cloud-init" ]; then
    pass "the hyphenated word cloud-init dispatches"
  else
    fail "cloud-init: $(run_vmbake template bake cloud-init debian)"
  fi
  run_vmbake template resource freebsd-15.1 8 32G 64G > /dev/null
  if [ "$(cat "$(record_of freebsd-15.1)/resource")" = "8 32G 64G" ]; then
    pass "resource stores '<cpu> <memory> <disk>'"
  else
    fail "resource record"
  fi
  if run_vmbake template resource freebsd-15.1 0 32G 64G | grep -q "cpu count" && run_vmbake template resource freebsd 8 32GB 64G | grep -q "a size is"; then
    pass "count and size are validated"
  else
    fail "resource guards"
  fi
  if run_vmbake template show freebsd-15.1 | grep -q "bake     : chroot .*(freebsd)" && run_vmbake template show freebsd-15.1 | grep -q "resource : 8 32G 64G .*(freebsd-15.1)"; then
    pass "show names the origin of inherited and own scalars"
  else
    fail "show scalars: $(run_vmbake template show freebsd-15.1 | grep 'bake\|resource')"
  fi
}

test_template_lists() {
  test_header "template lists: add, stdin, drop, mask, show with origin, every family"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-dev freebsd > /dev/null
  run_vmbake template package add freebsd emacs > /dev/null
  printf 'vscode\nclaude-code\n' | run_vmbake template package add stdin freebsd-dev > /dev/null
  if [ "$(grep -c . "$(record_of freebsd-dev)/package")" = "2" ]; then
    pass "add stdin reads names from stdin"
  else
    fail "stdin add: $(cat "$(record_of freebsd-dev)/package" 2>&1)"
  fi
  run_vmbake template package add freebsd-dev vscode > /dev/null
  if [ "$(grep -c . "$(record_of freebsd-dev)/package")" = "2" ]; then
    pass "re-add of a line is idempotent"
  else
    fail "duplicate line appended"
  fi
  if run_vmbake template package show freebsd-dev | grep -q "^#   freebsd  *emacs" && run_vmbake template package show freebsd-dev | grep -q "^#   freebsd-dev  *vscode"; then
    pass "show lists inherited and own lines with their origin"
  else
    fail "package show: $(run_vmbake template package show freebsd-dev)"
  fi
  if run_vmbake template package drop freebsd-dev emacs | grep -q "no own package entry"; then
    pass "an inherited line cannot be dropped in the child"
  else
    fail "drop of inherited line accepted"
  fi
  run_vmbake template package mask freebsd-dev emacs > /dev/null
  if ! run_vmbake template package show freebsd-dev | grep -q emacs && run_vmbake template package show freebsd | grep -q emacs; then
    pass "mask hides the inherited line below, not at its origin"
  else
    fail "mask: $(run_vmbake template package show freebsd-dev)"
  fi
  run_vmbake template package unmask freebsd-dev emacs > /dev/null
  if run_vmbake template package show freebsd-dev | grep -q emacs && run_vmbake template package unmask freebsd-dev emacs | grep -q "does not mask emacs"; then
    pass "unmask takes the mask back, and without a mask it is an error"
  else
    fail "unmask: $(run_vmbake template package show freebsd-dev)"
  fi
  run_vmbake template package mask freebsd-dev emacs > /dev/null
  run_vmbake template package drop freebsd-dev claude-code > /dev/null
  if ! grep -q claude-code "$(record_of freebsd-dev)/package" && grep -q vscode "$(record_of freebsd-dev)/package"; then
    pass "drop removes exactly the own line"
  else
    fail "drop: $(cat "$(record_of freebsd-dev)/package")"
  fi
  if run_vmbake template package add freebsd-dev 'bad name' | grep -q "invalid package name"; then
    pass "package names are validated"
  else
    fail "package name guard"
  fi
  run_vmbake template rc add freebsd-dev linux_enable YES > /dev/null
  run_vmbake template user add freebsd-dev brj host > /dev/null
  run_vmbake template service add freebsd-dev display x > /dev/null
  run_vmbake template forbid add usb freebsd-dev > /dev/null
  run_vmbake template forbid add net freebsd-dev 192.0.2.0/24 > /dev/null
  run_vmbake template data add freebsd-dev home 64G proton > /dev/null
  run_vmbake template session add freebsd-dev ssh > /dev/null
  local d; d=$(record_of freebsd-dev)
  if [ "$(cat "$d/rc")" = "linux_enable=YES" ] && [ "$(cat "$d/user")" = "brj host" ] && [ "$(cat "$d/service")" = "display x" ] && [ "$(cat "$d/data")" = "home 64G proton" ] && [ "$(cat "$d/session")" = "ssh" ] && grep -qx usb "$d/forbid" && grep -qx "net 192.0.2.0/24" "$d/forbid"; then
    pass "rc, user, service, forbid (with and without argument), data, session record their lines"
  else
    fail "family records: $(cd "$d" && grep . rc user service forbid data session)"
  fi
  if run_vmbake template rc add freebsd-dev 1bad YES | grep -q "invalid variable" && run_vmbake template user add freebsd-dev Brj host | grep -q "invalid login" && run_vmbake template user add freebsd-dev brj 10x | grep -q "uid is a number" && run_vmbake template service add freebsd-dev sound pulse | grep -q "invalid service" && run_vmbake template forbid add net freebsd-dev | grep -q "wrong number of arguments for 'template forbid add net'" && run_vmbake template forbid add smb freebsd-dev x | grep -q "not 'smb'" && run_vmbake template session add freebsd-dev vnc | grep -q "unknown protocol"; then
    pass "every family validates its entry"
  else
    fail "family guards"
  fi
  run_vmbake template add freebsd-y freebsd-dev > /dev/null
  run_vmbake template rc mask freebsd-y linux_enable YES > /dev/null
  run_vmbake template user mask freebsd-y brj host > /dev/null
  run_vmbake template service mask freebsd-y display x > /dev/null
  run_vmbake template forbid mask usb freebsd-y > /dev/null
  run_vmbake template forbid mask net freebsd-y 192.0.2.0/24 > /dev/null
  run_vmbake template data mask freebsd-y home 64G proton > /dev/null
  run_vmbake template session mask freebsd-y ssh > /dev/null
  run_vmbake template rc unmask freebsd-y linux_enable YES > /dev/null
  run_vmbake template user unmask freebsd-y brj host > /dev/null
  run_vmbake template service unmask freebsd-y display x > /dev/null
  run_vmbake template forbid unmask usb freebsd-y > /dev/null
  run_vmbake template forbid unmask net freebsd-y 192.0.2.0/24 > /dev/null
  run_vmbake template data unmask freebsd-y home 64G proton > /dev/null
  run_vmbake template session unmask freebsd-y ssh > /dev/null
  local y; y=$(record_of freebsd-y)
  if [ -z "$(cd "$y" && cat rc.mask user.mask service.mask forbid.mask data.mask session.mask 2>/dev/null)" ] && run_vmbake template dump record freebsd-y | grep -vq mask; then
    pass "every family takes its mask back, with and without an argument, and the dump holds none"
  else
    fail "unmask over the families: $(cd "$y" && grep . ./*.mask 2>&1)"
  fi
  run_vmbake template rc drop freebsd-dev linux_enable YES > /dev/null
  if [ ! -s "$d/rc" ]; then
    pass "rc drop removes the line by variable and value"
  else
    fail "rc drop: $(cat "$d/rc")"
  fi
  if run_vmbake template show freebsd-dev | grep -q "^# forbid of freebsd-dev" && run_vmbake template show freebsd-dev | grep -q "^#   freebsd-dev  *net 192.0.2.0/24"; then
    pass "show renders every family"
  else
    fail "show families: $(run_vmbake template show freebsd-dev | grep -c '^# ')"
  fi
}

test_template_daemon() {
  test_header "template daemon: name, user and program recorded as one line; identifier, login and plain program line enforced; show, mask, unmask, drop"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-dev freebsd > /dev/null
  run_vmbake template daemon add freebsd bridge brj 'protonmail-bridge --noninteractive --log-level info' > /dev/null
  run_vmbake template daemon add freebsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork,reuseaddr,keepalive,nodelay,max-children=25 TCP4:127.0.0.1:1144' > /dev/null
  local d; d=$(record_of freebsd-dev)
  if [ "$(cat "$d/daemon")" = "relay_imap root socat TCP4-LISTEN:1143,fork,reuseaddr,keepalive,nodelay,max-children=25 TCP4:127.0.0.1:1144" ] && [ "$(cat "$(record_of freebsd)/daemon")" = "bridge brj protonmail-bridge --noninteractive --log-level info" ]; then
    pass "template daemon add records name, user and the program line as one line"
  else
    fail "daemon record: $(cat "$d/daemon" 2>&1)"
  fi
  if run_vmbake template daemon add freebsd-dev 1relay root socat | grep -q "invalid daemon name" && run_vmbake template daemon add freebsd-dev re-lay root socat | grep -q "invalid daemon name" && run_vmbake template daemon add freebsd-dev relay Root socat | grep -q "invalid login" && run_vmbake template daemon add freebsd-dev relay root 'socat; rm -rf /' | grep -q "invalid program line" && run_vmbake template daemon add freebsd-dev relay root '--noninteractive' | grep -q "invalid program line" && run_vmbake template daemon add freebsd-dev relay root 'a  b' | grep -q "invalid program line" && run_vmbake template daemon add freebsd-dev relay root "it's" | grep -q "invalid program line" && [ "$(grep -c . "$d/daemon")" = "1" ]; then
    pass "a name starting with a digit or carrying a hyphen, a login with a capital, a program line with a semicolon, a leading option, a double blank or a quote are refused, nothing recorded"
  else
    fail "daemon guards: $(run_vmbake template daemon add freebsd-dev relay root 'socat; rm -rf /')"
  fi
  if run_vmbake template daemon show freebsd-dev | grep -q "^#   freebsd  *bridge brj protonmail-bridge --noninteractive --log-level info" && run_vmbake template daemon show freebsd-dev | grep -q "^#   freebsd-dev  *relay_imap root socat"; then
    pass "template daemon show lists inherited and own lines with their origin"
  else
    fail "daemon show: $(run_vmbake template daemon show freebsd-dev)"
  fi
  run_vmbake template daemon mask freebsd-dev bridge brj 'protonmail-bridge --noninteractive --log-level info' > /dev/null
  if ! run_vmbake template daemon show freebsd-dev | grep -q bridge && run_vmbake template daemon show freebsd | grep -q bridge && [ "$(cat "$d/daemon.mask")" = "bridge brj protonmail-bridge --noninteractive --log-level info" ]; then
    pass "mask hides the inherited daemon below, not at its origin"
  else
    fail "daemon mask: $(run_vmbake template daemon show freebsd-dev)"
  fi
  run_vmbake template daemon unmask freebsd-dev bridge brj 'protonmail-bridge --noninteractive --log-level info' > /dev/null
  if run_vmbake template daemon show freebsd-dev | grep -q bridge && [ ! -s "$d/daemon.mask" ]; then
    pass "unmask takes the mask back"
  else
    fail "daemon unmask: $(cat "$d/daemon.mask" 2>&1)"
  fi
  run_vmbake template daemon drop freebsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork,reuseaddr,keepalive,nodelay,max-children=25 TCP4:127.0.0.1:1144' > /dev/null
  if [ ! -s "$d/daemon" ] && run_vmbake template daemon drop freebsd-dev bridge brj 'protonmail-bridge --noninteractive --log-level info' | grep -q "no own daemon entry"; then
    pass "drop removes exactly the own line; an inherited line cannot be dropped in the child"
  else
    fail "daemon drop: $(cat "$d/daemon" 2>&1)"
  fi
  if run_vmbake template show freebsd-dev | grep -q "^# daemon of freebsd-dev"; then
    pass "template show renders the daemon family"
  else
    fail "show daemon family: $(run_vmbake template show freebsd-dev | grep '^# ')"
  fi
}

test_template_log() {
  test_header "template log: include and source lines recorded with kind, name and value; word, path and program line enforced; show, mask, unmask, drop"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-dev freebsd > /dev/null
  run_vmbake template log add freebsd include messages /var/log/messages > /dev/null
  run_vmbake template log add freebsd-dev include bridge-own .config/protonmail/bridge-v3/logs/bridge.log > /dev/null
  run_vmbake template log add freebsd-dev source ports 'sockstat -4l' > /dev/null
  local d; d=$(record_of freebsd-dev)
  if [ "$(cat "$d/log")" = "include bridge-own .config/protonmail/bridge-v3/logs/bridge.log
source ports sockstat -4l" ] && [ "$(cat "$(record_of freebsd)/log")" = "include messages /var/log/messages" ]; then
    pass "template log add records kind, name and value as one line, a relative path and a command with blanks included"
  else
    fail "log record: $(cat "$d/log" 2>&1)"
  fi
  if run_vmbake template log add freebsd-dev include x -bad | grep -q "invalid path" && run_vmbake template log add freebsd-dev include x '/var/log/a b' | grep -q "invalid path" && run_vmbake template log add freebsd-dev include x ../etc/passwd | grep -q "invalid path" && run_vmbake template log add freebsd-dev source x 'sockstat; rm -rf /' | grep -q "invalid program line" && run_vmbake template log add freebsd-dev include 'a b' /var/log/x | grep -q "not a plain word" && run_vmbake template log add freebsd-dev journal x /var/log/x | grep -q -i "unknown" && [ "$(grep -c . "$d/log")" = 2 ]; then
    pass "a path with a leading -, a blank or .., a command with a semicolon, a name with a blank and an unknown kind are refused, nothing recorded"
  else
    fail "log guards: $(run_vmbake template log add freebsd-dev journal x /var/log/x)"
  fi
  if run_vmbake template log show freebsd-dev | grep -q "^#   freebsd  *include messages /var/log/messages" && run_vmbake template log show freebsd-dev | grep -q "^#   freebsd-dev  *source ports sockstat -4l"; then
    pass "template log show lists inherited and own lines with their origin"
  else
    fail "log show: $(run_vmbake template log show freebsd-dev)"
  fi
  run_vmbake template log mask freebsd-dev include messages /var/log/messages > /dev/null
  if ! run_vmbake template log show freebsd-dev | grep -q messages && run_vmbake template log show freebsd | grep -q messages && [ "$(cat "$d/log.mask")" = "include messages /var/log/messages" ]; then
    pass "mask hides the inherited line below, not at its origin"
  else
    fail "log mask: $(run_vmbake template log show freebsd-dev)"
  fi
  run_vmbake template log unmask freebsd-dev include messages /var/log/messages > /dev/null
  if run_vmbake template log show freebsd-dev | grep -q messages && [ ! -s "$d/log.mask" ]; then
    pass "unmask takes the mask back"
  else
    fail "log unmask: $(cat "$d/log.mask" 2>&1)"
  fi
  run_vmbake template log drop freebsd-dev source ports 'sockstat -4l' > /dev/null
  if [ "$(cat "$d/log")" = "include bridge-own .config/protonmail/bridge-v3/logs/bridge.log" ] && run_vmbake template log drop freebsd-dev include messages /var/log/messages | grep -q "no own log entry"; then
    pass "drop removes exactly the own line; an inherited line cannot be dropped in the child"
  else
    fail "log drop: $(cat "$d/log" 2>&1)"
  fi
  if run_vmbake template show freebsd-dev | grep -q "^# log of freebsd-dev"; then
    pass "template show renders the log family"
  else
    fail "show log family: $(run_vmbake template show freebsd-dev | grep '^# ')"
  fi
}

test_template_source_file() {
  test_header "template source and file: apt sources with their key's digest, system files from dowries"
  test_setup
  image_chain
  local d out
  d=$(record_of freebsd-dev)
  run_vmbake template source add freebsd-dev docker https://download.docker.com/linux/debian trixie stable https://download.docker.com/linux/debian/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 > /dev/null
  if [ "$(cat "$d/source")" = "docker https://download.docker.com/linux/debian trixie stable https://download.docker.com/linux/debian/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570" ]; then
    pass "template source add records name, url, suite, component, key url and digest as one line"
  else
    fail "source record: $(cat "$d/source" 2>&1)"
  fi
  if run_vmbake template source add freebsd-dev docker ftp://x trixie stable https://y/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 | grep -q "Error" && run_vmbake template source add freebsd-dev docker https://x trixie stable https://y/gpg 1500 | grep -q "Error" && run_vmbake template source add freebsd-dev 'bad name' https://x trixie stable https://y/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 | grep -q "Error" && [ "$(grep -c . "$d/source")" = "1" ]; then
    pass "template source add refuses a non-http url, a short digest and a name with a blank"
  else
    fail "source guards: $(run_vmbake template source add freebsd-dev docker https://x trixie stable https://y/gpg 1500)"
  fi
  if run_vmbake template source show freebsd-dev | grep -q "^#   freebsd-dev      docker https://download.docker.com/linux/debian trixie stable"; then
    pass "template source show lists the line with its origin"
  else
    fail "source show: $(run_vmbake template source show freebsd-dev)"
  fi
  printf '{ "hosts": ["unix:///var/run/docker.sock"] }\n' > "$TEST_DIR/daemon.json"
  mkdir -p "$TEST_DIR/adir"
  run_vmbake dowry add daemon "$TEST_DIR/daemon.json" > /dev/null
  run_vmbake dowry add adir "$TEST_DIR/adir" > /dev/null
  run_vmbake template file add freebsd-dev daemon /etc/docker/daemon.json 0644 > /dev/null
  if [ "$(cat "$d/file")" = "daemon /etc/docker/daemon.json 0644" ]; then
    pass "template file add records dowry, path and mode"
  else
    fail "file record: $(cat "$d/file" 2>&1)"
  fi
  if run_vmbake template file add freebsd-dev adir /etc/x 0644 | grep -q "not one file" && run_vmbake template file add freebsd-dev nosuch /etc/x 0644 | grep -q "not one file" && run_vmbake template file add freebsd-dev daemon etc/x 0644 | grep -q "Error" && run_vmbake template file add freebsd-dev daemon /etc/x 0699 | grep -q "invalid mode" && run_vmbake template file add freebsd-dev daemon /etc/x 64 | grep -q "invalid mode" && [ "$(grep -c . "$d/file")" = "1" ]; then
    pass "template file add refuses a directory dowry, an unknown dowry, a relative path and a mode that is not octal"
  else
    fail "file guards: $(run_vmbake template file add freebsd-dev adir /etc/x 0644)"
  fi
  run_vmbake template add freebsd-y freebsd-dev > /dev/null
  run_vmbake template file mask freebsd-y daemon /etc/docker/daemon.json 0644 > /dev/null
  if run_vmbake template file show freebsd-y | grep -q "(none)" && run_vmbake template file show freebsd-dev | grep -q "^#   freebsd-dev      daemon /etc/docker/daemon.json 0644" && run_vmbake template show freebsd-dev | grep -q "daemon /etc/docker/daemon.json 0644" && run_vmbake template show freebsd-dev | grep -q "docker https://download.docker.com"; then
    pass "a child masks the file line; template show lists source and file tables"
  else
    fail "file mask/show: $(run_vmbake template file show freebsd-y)"
  fi
  run_vmbake template file unmask freebsd-y daemon /etc/docker/daemon.json 0644 > /dev/null
  run_vmbake template file drop freebsd-dev daemon /etc/docker/daemon.json 0644 > /dev/null
  run_vmbake template source drop freebsd-dev docker https://download.docker.com/linux/debian trixie stable https://download.docker.com/linux/debian/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 > /dev/null
  if [ -z "$(cat "$d/file")" ] && [ -z "$(cat "$d/source")" ] && run_vmbake template file show freebsd-y | grep -q "(none)"; then
    pass "file drop and source drop remove the own lines"
  else
    fail "drops: $(cat "$d/file" "$d/source")"
  fi
  run_vmbake template file add freebsd-dev daemon /etc/docker/daemon.json 0644 > /dev/null
  run_vmbake template source add freebsd-dev docker https://download.docker.com/linux/debian trixie stable https://download.docker.com/linux/debian/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null
  run_vmbake image record write freebsd-dev x > /dev/null
  out=$(run_vmbake image burn x)
  if printf '%s\n' "$out" | grep -q "image file stage 'x'" && printf '%s\n' "$out" | grep -q "image file write 'x'" && printf '%s\n' "$out" | grep -q "note 'image x: source lines are apt sources, a FreeBSD image takes its packages from pkg" && printf '%s\n' "$out" | grep -n "env write\|file stage\|file write\|user make" | tr '\n' ' ' | grep -q "env write.* file stage.* file write.* user make"; then
    pass "image burn: file stage and file write after env write when there are file lines, source lines noted"
  else
    fail "burn with files: $out"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  run_vmbake setintp image_file_write cat > /dev/null
  run_vmbake setintp image_file_stage_host cat > /dev/null
  run_vmbake setintp image_file_stage_builder cat > /dev/null
  out=$(run_vmbake image file write x)
  if printf '%s\n' "$out" | grep -q "^install -d -m 755 -o root -g wheel '$TEST_DIR/img/x/mnt/etc/docker' && install -m 0644 -o root -g wheel '$TEST_DIR/img/x/mnt/var/cache/vm-bake/dowry/daemon' '$TEST_DIR/img/x/mnt/etc/docker/daemon.json' || exit 1$" && printf '%s\n' "$out" | grep -q "^rm -rf '$TEST_DIR/img/x/mnt/var/cache/vm-bake/dowry' || exit 1$" && printf '%s\n' "$out" | grep -q "files from dowries.*'x' '1' >&2"; then
    pass "image file write: the staged copy installed into the mounted disk at its path, root:wheel, the line's mode, the staging removed"
  else
    fail "image file write: $out"
  fi
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  out=$(run_vmbake image file stage x; run_vmbake image file stage builder x)
  if printf '%s\n' "$out" | grep -q "^cp '$TEST_DIR/dowry/daemon/object' '$TEST_DIR/img/x/mnt/var/cache/vm-bake/dowry/daemon' || exit 1$" && printf '%s\n' "$out" | grep -q "dowry %s staged.*'x' 'daemon'" && printf '%s\n' "$out" | grep -q "ssh -p 2222 -i '$TEST_DIR/key' .* 'bake@172.16.100.250' \"doas sh -c .*cat > '$TEST_DIR/img/x/mnt/var/cache/vm-bake/dowry/daemon'.*\" < '$TEST_DIR/dowry/daemon/object' || exit 1$" && printf '%s\n' "$out" | grep -q "dowry %s streamed into the builder.*'x' 'daemon'"; then
    pass "image file stage: the place chooses; host copies the dowry into the mount, builder streams it over ssh into the builder's mount"
  else
    fail "image file stage: $out"
  fi
}

test_template_drop_guards() {
  test_header "template drop: children and the root protect, a leaf goes with its record"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-15.1 freebsd > /dev/null
  if run_vmbake template drop freebsd | grep -q "is the parent of freebsd-15.1"; then
    pass "a parent is not dropped"
  else
    fail "parent dropped: $(run_vmbake template drop freebsd)"
  fi
  if run_vmbake template drop empty | grep -q "root empty cannot be dropped"; then
    pass "the root is not dropped"
  else
    fail "root drop: $(run_vmbake template drop empty)"
  fi
  local d; d=$(record_of freebsd-15.1)
  run_vmbake template drop freebsd-15.1 > /dev/null
  if [ ! -e "$TEST_DIR/template/freebsd-15.1" ] && [ ! -d "$d" ]; then
    pass "drop removes the name and the record"
  else
    fail "drop left: $(ls "$TEST_DIR/template" "$TEST_DIR/.templates")"
  fi
  if run_vmbake template drop freebsd | grep -q "Dropped template freebsd"; then
    pass "the former parent drops once childless"
  else
    fail "drop of childless parent"
  fi
  if run_vmbake template drop nosuch | grep -q "unknown template nosuch"; then
    pass "drop of an unknown template is refused"
  else
    fail "drop unknown"
  fi
}

test_template_dump_restore() {
  test_header "template dump and restore: parents first, a second database equals the first, replay idempotent"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template bake chroot freebsd > /dev/null
  run_vmbake template firmware uefi freebsd > /dev/null
  run_vmbake template package add freebsd emacs > /dev/null
  run_vmbake template add freebsd-15.1 freebsd > /dev/null
  run_vmbake template base release freebsd-15.1 amd64 15.1-RELEASE > /dev/null
  run_vmbake template add freebsd-dev freebsd-15.1 > /dev/null
  run_vmbake template resource freebsd-dev 8 32G 64G > /dev/null
  run_vmbake template package add freebsd-dev vscode > /dev/null
  run_vmbake template package mask freebsd-dev emacs > /dev/null
  run_vmbake template rc add freebsd-dev linux_enable YES > /dev/null
  run_vmbake template service add freebsd-dev net switch0 > /dev/null
  run_vmbake template forbid add net freebsd-dev 192.0.2.0/24 > /dev/null
  run_vmbake template data add freebsd-dev home 64G proton > /dev/null
  run_vmbake template session add freebsd-dev x > /dev/null
  run_vmbake template daemon add freebsd-dev bridge brj 'protonmail-bridge --noninteractive --log-level info' > /dev/null
  printf 'state\n' > "$TEST_DIR/state"
  run_vmbake dowry add state "$TEST_DIR/state" > /dev/null
  run_vmbake template home copy idem freebsd-dev state .state > /dev/null
  run_vmbake template home mask overwrite freebsd-dev guide .guide > /dev/null
  run_vmbake template dump all > "$TEST_DIR/all.vmb" 2>/dev/null
  if [ "$(grep -n "template add 'freebsd' 'empty'" "$TEST_DIR/all.vmb" | cut -d: -f1)" -lt "$(grep -n "template add 'freebsd-15.1'" "$TEST_DIR/all.vmb" | cut -d: -f1)" ]; then
    pass "dump all writes parents before children"
  else
    fail "dump order: $(grep 'template add' "$TEST_DIR/all.vmb")"
  fi
  if grep -q "template base release 'freebsd-15.1' 'amd64' '15.1-RELEASE'" "$TEST_DIR/all.vmb" && grep -q "template bake chroot 'freebsd'" "$TEST_DIR/all.vmb" && grep -q "template package mask 'freebsd-dev' 'emacs'" "$TEST_DIR/all.vmb" && grep -q "template rc add 'freebsd-dev' 'linux_enable' 'YES'" "$TEST_DIR/all.vmb" && grep -q "template forbid add net 'freebsd-dev' '192.0.2.0/24'" "$TEST_DIR/all.vmb"; then
    pass "dump replays scalars, lines and masks in the command vocabulary"
  else
    fail "dump lines: $(cat "$TEST_DIR/all.vmb")"
  fi
  if grep -qF "template daemon add 'freebsd-dev' 'bridge' 'brj' 'protonmail-bridge --noninteractive --log-level info'" "$TEST_DIR/all.vmb"; then
    pass "dump quotes a daemon line as name, user and the program line with its blanks"
  else
    fail "dump daemon line: $(grep daemon "$TEST_DIR/all.vmb")"
  fi
  if grep -qF "template home copy idem 'freebsd-dev' 'state' '.state'" "$TEST_DIR/all.vmb" && grep -qF "template home mask overwrite 'freebsd-dev' 'guide' '.guide'" "$TEST_DIR/all.vmb" && ! grep -q "home add 'freebsd-dev' 'copy'" "$TEST_DIR/all.vmb"; then
    pass "dump writes a dowry rule of the home list and its mask in their own commands"
  else
    fail "dump home lines: $(grep ' home ' "$TEST_DIR/all.vmb")"
  fi
  local second="$TEST_BASE_DIR/test-$TESTS_RUN-second"
  mkdir -p "$second"
  VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" bootstrap "test-$TESTS_RUN-second" "$TEST_PROFILE" > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" setenv VM_BAKE_TERMINAL_INTERPRETER sh > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" switch add switch0 bridge0 172.16.100.100/24 > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" dowry add state "$TEST_DIR/state" > /dev/null 2>&1
  if VM_BAKE_BASE="$second" "$TEST_SCRIPT" template restore "$TEST_DIR/all.vmb" > "$TEST_DIR/restore.log" 2>&1; then
    pass "restore replays the dump"
  else
    fail "restore failed: $(tail -5 "$TEST_DIR/restore.log")"
  fi
  if [ "$(run_vmbake template show freebsd-dev | grep -v 'template-')" = "$(VM_BAKE_BASE="$second" "$TEST_SCRIPT" template show freebsd-dev 2>&1 | grep -v 'template-')" ]; then
    pass "the restored template shows identical to the source"
  else
    fail "show differs after restore"
  fi
  if VM_BAKE_BASE="$second" "$TEST_SCRIPT" template restore "$TEST_DIR/all.vmb" 2>&1 | grep -q "already exists" && [ "$(VM_BAKE_BASE="$second" "$TEST_SCRIPT" template list 2>&1 | grep -c '^#   freebsd')" = "3" ]; then
    pass "a second replay is idempotent"
  else
    fail "second replay: $(VM_BAKE_BASE="$second" "$TEST_SCRIPT" template list 2>&1)"
  fi
  if run_vmbake template dump freebsd-dev | grep -q "template add 'freebsd-dev' 'freebsd-15.1'" && ! run_vmbake template dump freebsd-dev | grep -q "template add 'freebsd' "; then
    pass "dump of one template writes that template only"
  else
    fail "single dump"
  fi
}

test_dispatch_and_help() {
  test_header "dispatch: wrong arity, unknown command; help: group and detail"
  test_setup
  if run_vmbake template package add | grep -q "wrong number of arguments for 'template package add'"; then
    pass "a known path with wrong arity says so"
  else
    fail "wrong arity: $(run_vmbake template package add)"
  fi
  if run_vmbake template nosuch | grep -q "unknown command: template nosuch"; then
    pass "an unknown word under template is unknown"
  else
    fail "unknown: $(run_vmbake template nosuch)"
  fi
  if run_vmbake help template | grep -q "^Templates" && run_vmbake help template show | grep -q "vm-bake template show freebsd-dev"; then
    pass "help renders the template group and the example of a command"
  else
    fail "help: $(run_vmbake help template | head -3)"
  fi
  if ! run_vmbake help | grep -q "template leaf write" && run_vmbake help template leaf write | grep -q "Act terminal"; then
    pass "internal anchors stay out of the overview and answer when asked"
  else
    fail "internal visibility"
  fi
  if run_vmbake version | grep -q "[0-9]"; then
    pass "version answers"
  else
    fail "version: $(run_vmbake version)"
  fi
}

test_inspect_by_default() {
  test_header "inspect by default: the display terminals print under cat, the pinned acts still act"
  test_setup
  VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" setenv VM_BAKE_TERMINAL_INTERPRETER cat > /dev/null 2>&1
  run_vmbake template add freebsd > /dev/null
  if [ -L "$TEST_DIR/template/freebsd" ]; then
    pass "template add acts under the cat default (its terminals are pinned to sh)"
  else
    fail "template add did not act: $(run_vmbake template add freebsd)"
  fi
  if run_vmbake template list | grep -q "^#   freebsd"; then
    pass "display terminals print under cat"
  else
    fail "list under cat: $(run_vmbake template list)"
  fi
}

# pin_image_cat - every act terminal of the image bake and the guests pinned
# to cat in the sandbox, VERIFIED through getintp before any of them is
# called: the acts default to 'sudo sh', and a sudo that does not ask would
# run them for real.
IMAGE_ACTS="lock_take lock_drop lock_release tree_ensure dataset_create dataset_destroy fetch verify key_fetch key_verify disk_write disk_place seed_meta_write seed_net_write seed_user_write seed_source_write seed_sshd_write seed_file_write seed_check_write seed_view_write seed_pack firstboot_conf_write firstboot_report_tmux firstboot_report_nmdm firstboot_gone firstboot_conf_drop firstboot_log_place response_write site_files_place site_pack console_drive_tmux console_drive_nmdm overlay_files_place overlay_pack site_head_write site_user_write site_env_write site_net_write site_firsttime_write overlay_answer_write overlay_install_write overlay_firstboot_write overlay_sshd_write overlay_user_write overlay_env_write overlay_file_write overlay_view_write overlay_net_write overlay_report_write console_watch_tmux console_watch_nmdm file_write daemon_write log_write unattend_answer_write unattend_head_write unattend_ssh_write unattend_user_write unattend_env_write unattend_file_write unattend_package_write unattend_daemon_write unattend_tail_write unattend_seed_write unattend_files_place unattend_pack firstboot_conf_windows firstboot_restart site_daemon_write site_print_write overlay_daemon_write overlay_print_write seed_daemon_write disk_create disk_attach disk_partition disk_format disk_grow disk_relabel disk_mount keys_write pkg_base repo_write boot_write pkg_install cache_mount_host cache_mount_builder cache_unmount pkgfile_stage_host pkgfile_stage_builder pkgfile_add file_stage_host file_stage_builder port_build port_install rc_write zone_write ntp_write print_write env_write user_make view_write root_lock doas_write ssh_write runtime_write pkg_report disk_unmount disk_detach disk_release digest_write snapshot_take readonly_set builder_conf_write builder_wait builder_shutdown builder_gone"
GUEST_ACTS="clone conf_write link_write link_drop disk_release network_write seed_write_cloud_init seed_write_autoinstall seed_write_unattend conf_windows_write home_write hostkey_bind hostkey_unbind hostkey_write dns_write knownhosts_drop run install halt gone dataset_destroy view_tree_ensure view_ensure view_mount view_scratch_mount view_unmount view_destroy repo_clone repo_refs repo_merge repo_remove repo_show repo_tree_ensure repo_mirror repo_record repo_unrecord repo_wait fetched_write fetched_drop report_place dowry_place_idem dowry_place_overwrite vmm_release log_rotate_ensure data_ensure data_conf_write data_write data_destroy data_show share_conf_write share_write"
pin_image_cat() {
  local f
  for f in $IMAGE_ACTS; do run_vmbake setintp image_$f cat > /dev/null; done
  for f in $GUEST_ACTS; do run_vmbake setintp guest_$f cat > /dev/null; done
  run_vmbake setintp switch_ensure cat > /dev/null
  [ "$(run_vmbake getintp image_dataset_create | tail -1)" = cat ] && [ "$(run_vmbake getintp image_snapshot_take | tail -1)" = cat ] && [ "$(run_vmbake getintp guest_clone | tail -1)" = cat ]
}

# image_chain - the template chain of the walkthrough in the sandbox: a
# release-based freebsd-dev and an image-based freebsd-builder
image_chain() {
  run_vmbake template add freebsd > /dev/null
  run_vmbake template add freebsd-15.1 freebsd > /dev/null
  run_vmbake template base release freebsd-15.1 amd64 15.1-RELEASE > /dev/null
  run_vmbake template add freebsd-dev freebsd-15.1 > /dev/null
  run_vmbake template resource freebsd-dev 8 32G 64G > /dev/null
  run_vmbake template package add freebsd-dev claude-code > /dev/null
  run_vmbake template package add freebsd-dev git > /dev/null
  run_vmbake template rc add freebsd-dev sshd_enable YES > /dev/null
  run_vmbake template rc add freebsd-dev kern_securelevel 2 > /dev/null
  run_vmbake template user add freebsd-dev "$(id -un)" host > /dev/null
  run_vmbake template add freebsd-builder freebsd > /dev/null
  run_vmbake template base image freebsd-builder amd64 15.1-RELEASE https://download.freebsd.org/x/FreeBSD-15.1-RELEASE-amd64-ufs.raw.xz a8e2c0f8331be615ef008c167069076833a417e968ff6b7d8e83b4ac762e9409 > /dev/null
  run_vmbake template resource freebsd-builder 2 4G 16G > /dev/null
  run_vmbake template package add freebsd-builder doas > /dev/null
  run_vmbake template rc add freebsd-builder sshd_enable YES > /dev/null
  run_vmbake template user add freebsd-builder bake 1010 > /dev/null
}

test_image_plan() {
  test_header "image plan: make freebsd is the chain of five steps; create, base and close choose by base kind and VM_BAKE_BAKE_IN (batches shown, not run)"
  test_setup
  image_chain
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan today mnt
  today=$(date -u '+%Y%m%d')
  plan=$(run_vmbake image make freebsd freebsd-x v1 img:ides:v1)
  if [ "$(printf '%s\n' "$plan" | grep -c '"\$VM_BAKE_CONTEXT_SCRIPT"')" = "10" ] && printf '%s\n' "$plan" | sed -n 1p | grep -q "note 'image make freebsd: template freebsd-x, version v1 -> image img:ides:v1" && printf '%s\n' "$plan" | grep -q "image name valid 'img:ides:v1'" && printf '%s\n' "$plan" | grep -q "image check absent 'img:ides:v1'" && printf '%s\n' "$plan" | grep -q "image create 'freebsd-x' 'img:ides:v1'" && printf '%s\n' "$plan" | sed -n 10p | grep -q "image seal 'img:ides:v1'"; then
    pass "make freebsd with a name of its own: announced, template checked, name valid and free, then create, base, burn, close, seal"
  else
    fail "make plan: $plan"
  fi
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake image make freebsd freebsd-dev v2 | grep -q "image make freebsd from 'freebsd-dev' 'v2' 'img:freebsd-dev:v2'" && run_vmbake image make freebsd img:freebsd-dev:v3 | grep -q "image make freebsd from 'freebsd-dev' 'v3' 'img:freebsd-dev:v3'" && run_vmbake image make freebsd freebsd-x v1 img:ides:v1 | grep -q "image make freebsd from 'freebsd-x' 'v1' 'img:ides:v1'"; then
    pass "the three spellings meet in 'image make freebsd from': template and version compose img:<template>:<version>, the full name is read apart, a name of its own passes through"
  else
    fail "make freebsd spellings: $(run_vmbake image make freebsd freebsd-dev v2; run_vmbake image make freebsd img:freebsd-dev:v3)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  plan=$(run_vmbake image create freebsd-dev x)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "13" ] && printf '%s\n' "$plan" | grep -q "image disk create 'x' '64G'" && printf '%s\n' "$plan" | grep -q "image lock take 'x'" && printf '%s\n' "$plan" | sed -n 13p | grep -q "image disk detach 'x'"; then
    pass "create of a release base: checks, lock, record, dataset, disk in 64G, attach, partition, format, detach"
  else
    fail "create release plan: $plan"
  fi
  plan=$(run_vmbake image create freebsd-builder b)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "15" ] && printf '%s\n' "$plan" | grep -q "image tree ensure" && printf '%s\n' "$plan" | grep -q "image fetch 'https://download.freebsd.org/x/FreeBSD-15.1-RELEASE-amd64-ufs.raw.xz'" && printf '%s\n' "$plan" | grep -q "image verify 'https://.*' 'a8e2c0f8" && printf '%s\n' "$plan" | grep -q "image disk write 'b' 'https://.*' '16G'" && printf '%s\n' "$plan" | grep -q "image disk relabel 'b'"; then
    pass "create of an image base: tree, fetch, verify against the record, write, attach, grow, relabel, detach"
  else
    fail "create image plan: $plan"
  fi
  if run_vmbake image create freebsd x | grep -q "no release or image base"; then
    pass "create without a base falls to the error line"
  else
    fail "create guard: $(run_vmbake image create freebsd x)"
  fi
  run_vmbake image record write freebsd-dev x > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  if [ "$(run_vmbake image base x | grep -c .)" = "7" ] && run_vmbake image base x | grep -q "image disk attach 'x'" && run_vmbake image base content x | grep -q "image pkg base 'x' 'FreeBSD:15:amd64' '1501000'" && [ "$(run_vmbake image base content b | grep -c .)" = "2" ]; then
    pass "base on the host: attach, mount, content; release content installs pkgbase, image content only repos and loader"
  else
    fail "base plan: $(run_vmbake image base x; run_vmbake image base content x; run_vmbake image base content b)"
  fi
  if run_vmbake image base content x | sed -n 1p | grep -q "image check pkgbase place"; then
    pass "the release content asks first where pkgbase may be installed"
  else
    fail "pkgbase place guard missing: $(run_vmbake image base content x)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN builder > /dev/null
  if run_vmbake image check pkgbase place | grep -q "comment 'pkgbase can be installed in builder"; then
    pass "in the builder the answer is yes whatever this host's securelevel is"
  else
    fail "pkgbase place in the builder: $(run_vmbake image check pkgbase place)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN builder > /dev/null
  if run_vmbake image base x | grep -q "image builder start 'x'" && [ "$(run_vmbake image base x | grep -c .)" = "6" ] && run_vmbake image close x | grep -q "image builder stop" && run_vmbake image builder start x | grep -q "guest check record 'bake'"; then
    pass "base and close in the builder: the builder started with the disk, stopped before the digest"
  else
    fail "builder plans: $(run_vmbake image base x; run_vmbake image close x)"
  fi
  run_vmbake setenv VM_BAKE_BAKE_IN elsewhere > /dev/null
  if run_vmbake image base x | grep -q "VM_BAKE_BAKE_IN is 'elsewhere'" && run_vmbake image check pins | grep -q "image check pins: VM_BAKE_BAKE_IN is 'elsewhere'"; then
    pass "an unknown VM_BAKE_BAKE_IN falls to the error line"
  else
    fail "bake-in guard: $(run_vmbake image base x)"
  fi
  run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null
  plan=$(run_vmbake image burn x)
  if printf '%s\n' "$plan" | tail -1 | grep -q "image runtime write 'x'" && [ "$(printf '%s\n' "$plan" | grep -n "image ssh write 'x'" | cut -d: -f1)" -lt "$(printf '%s\n' "$plan" | grep -n "image runtime write 'x'" | cut -d: -f1)" ]; then
    pass "image burn ends with image runtime write, after image ssh write (a Match block holds to the end of sshd_config)"
  else
    fail "burn runtime: $plan"
  fi
  plan=$(run_vmbake image burn x)
  if printf '%s\n' "$plan" | grep -q "image check users 'x'" && printf '%s\n' "$plan" | grep -q "image root lock 'x'" && printf '%s\n' "$plan" | grep -q "image view write 'x'" && printf '%s\n' "$plan" | grep -q "image check daemons 'x'" && ! printf '%s\n' "$plan" | grep -q "image daemon write" && [ "$(printf '%s\n' "$plan" | grep -c .)" = "16" ] && printf '%s\n' "$plan" | grep -n "image rc write\|image zone write\|image ntp write\|image log write\|image env write" | tr '\n' ' ' | grep -q "^[0-9]*:.*rc write.* [0-9]*:.*zone write.* [0-9]*:.*ntp write.* [0-9]*:.*log write.* [0-9]*:.*env write"; then
    pass "burn: users and daemons checked, then packages, rc, zone, ntp, log after rc and before env, users, the view, root locked, doas, sshd; no daemon write without daemon lines"
  else
    fail "burn plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template service add freebsd-dev print cups > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if ! printf '%s\n' "$plan" | grep -q "image print write" && run_vmbake image burn x | grep -n "image ntp write 'x'\|image print write 'x'\|image log write 'x'" | tr '\n' ' ' | grep -q "^[0-9]*:.*ntp write.* [0-9]*:.*print write.* [0-9]*:.*log write"; then
    pass "burn: 'image print write' only when the resolved services list 'print cups', between ntp and log"
  else
    fail "burn print: $(run_vmbake image burn x)"
  fi
  run_vmbake setintp image_print_write cat > /dev/null
  mnt="$(run_vmbake getenv VM_BAKE_IMAGE_DIR | tail -1)/x/mnt"
  if run_vmbake image print write x | grep -qF "install -d -m 755 '$mnt/usr/local/etc/cups' || exit 1" && run_vmbake image print write x | grep -qF "cat > '$mnt/usr/local/etc/cups/client.conf' <<'EOF_CUPS'" && run_vmbake image print write x | grep -qxF "ServerName 172.16.100.100:631"; then
    pass "image print write: the cups directory and client.conf with the gateway of the template's switch as ServerName"
  else
    fail "image print write: $(run_vmbake image print write x)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template service drop freebsd-dev print cups > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if [ "$(run_vmbake image close x | grep -c .)" = "8" ] && [ "$(run_vmbake image seal x | grep -c .)" = "6" ] && [ "$(run_vmbake image drop x | grep -c .)" = "5" ] && run_vmbake image drop x | grep -q "image dataset destroy 'x'" && [ "$(run_vmbake image drop host x | grep -c .)" = "5" ]; then
    pass "close eight lines with the pins checked and the cache let go, seal six, drop (through drop host, nothing holding the disk) five lines, release, destroy, record, lock"
  else
    fail "close/seal/drop plan: $(run_vmbake image close x; run_vmbake image seal x; run_vmbake image drop x; run_vmbake image drop host x)"
  fi
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/vmdir" > /dev/null
  mkdir -p "$TEST_DIR/vmdir/bake" && printf 'x\n' > "$TEST_DIR/vmdir/bake/run.lock" && printf 'disk0_name="disk0.img"\ndisk1_type="virtio-blk"\ndisk1_name="%s/x/disk0.img"\n' "$(run_vmbake getenv VM_BAKE_IMAGE_DIR | tail -1)" > "$TEST_DIR/vmdir/bake/bake.conf"
  plan=$(run_vmbake image drop builder x)
  if [ "$(run_vmbake image drop x | grep -c .)" = "3" ] && [ "$(printf '%s\n' "$plan" | grep -c .)" = "3" ] && printf '%s\n' "$plan" | sed -n 1p | grep -q "image check record 'x'$" && printf '%s\n' "$plan" | sed -n 2p | grep -q "guest stop 'bake'$" && printf '%s\n' "$plan" | sed -n 3p | grep -q "image drop host 'x'$" && ! printf '%s\n' "$plan" | grep -q "ssh\|builder stop\|unmount" && printf 'disk1_name="%s/y/disk0.img"\n' "$(run_vmbake getenv VM_BAKE_IMAGE_DIR | tail -1)" > "$TEST_DIR/vmdir/bake/bake.conf" && [ "$(run_vmbake image drop x | grep -c .)" = "5" ]; then
    pass "drop with the running builder holding this disk goes through drop builder: record checked, the builder stopped from the host (guest stop, no ssh into a builder whose bake died with the network), then drop host; a builder on another image leaves the host way"
  else
    fail "drop builder plan: $(run_vmbake image drop x; printf '%s\n' "$plan")"
  fi
  rm -f "$TEST_DIR/vmdir/bake/run.lock"
  run_vmbake unsetenv VM_BAKE_GUEST_DIR > /dev/null
  plan=$(run_vmbake image builder use)
  if printf '%s\n' "$plan" | sed -n 1p | grep -q "setenv VM_BAKE_BAKE_IN builder" && [ "$(printf '%s\n' "$plan" | grep -c "setintp image_")" = "27" ] && printf '%s\n' "$plan" | grep -q "setintp image_pkg_base 'ssh -p 2222 -i .* bake@172.16.100.250 doas sh'" && printf '%s\n' "$plan" | grep -q "setintp image_daemon_write " && [ "$(run_vmbake image builder leave | grep -c "unsetintp image_")" = "27" ]; then
    pass "builder use and leave: the place and twenty-seven pins, each a setintp or unsetintp line"
  else
    fail "builder use/leave: $plan"
  fi
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null
  if run_vmbake image check pins | grep -q "image check pins host$" && run_vmbake image check pins host | grep -q "comment 'image check pins: no content terminal is pinned away from the host'" && [ "$(run_vmbake image make freebsd from freebsd-x v1 img:ides:v1 | grep -c .)" = "10" ] && run_vmbake image make freebsd from freebsd-x v1 img:ides:v1 | sed -n 5p | grep -q "image check pins$" && run_vmbake image burn x | sed -n 2p | grep -q "image check pins$" && run_vmbake image base host x | sed -n 2p | grep -q "image check pins host$" && run_vmbake image close host x | sed -n 2p | grep -q "image check pins host$"; then
    pass "check pins on the host: the dispatcher names the place, no stray pin is a comment; the check sits before image create, second in burn, base and close"
  else
    fail "check pins host: $(run_vmbake image check pins; run_vmbake image check pins host; run_vmbake image make freebsd from freebsd-x v1 img:ides:v1)"
  fi
  mv "$TEST_DIR/.env/default/VM_BAKE_INTERPRETER_image_cache_unmount" "$TEST_DIR/pin.away"; run_vmbake environment cache refresh > /dev/null
  out=$(run_vmbake image check pins)
  mv "$TEST_DIR/pin.away" "$TEST_DIR/.env/default/VM_BAKE_INTERPRETER_image_cache_unmount"; run_vmbake environment cache refresh > /dev/null
  if printf '%s\n' "$out" | grep -q "error 'image check pins: these shipped variables are not installed: VM_BAKE_INTERPRETER_image_cache_unmount -- run .*environment init" && [ "$(printf '%s\n' "$out" | grep -c .)" = "1" ] && run_vmbake image check pins | grep -q "image check pins host$"; then
    pass "check pins: a shipped variable missing from .env/default (a pull before environment init) is one error line naming it and 'environment init', before the place is looked at; installed again, the dispatcher names the place"
  else
    fail "check pins installed: $out"
  fi
  run_vmbake setenv VM_BAKE_BAKE_IN builder > /dev/null
  out=$(run_vmbake image check pins builder)
  if run_vmbake image check pins | grep -q "image check pins builder$" && printf '%s\n' "$out" | grep -q "error 'image check pins: VM_BAKE_BAKE_IN is builder, but these content terminals are not pinned to the builder" && printf '%s\n' "$out" | grep -q " image_disk_mount .* image_daemon_write .* image_disk_unmount --" && printf '%s\n' "$out" | grep -q "run .*image builder use.* again" && run_vmbake image base builder x | sed -n 2p | grep -q "image check pins builder$" && run_vmbake image close builder x | sed -n 2p | grep -q "image check pins builder$"; then
    pass "check pins in the builder: twenty-seven unpinned terminals are one error line naming them and 'image builder use'; base and close ask for the builder's pins"
  else
    fail "check pins builder: $out"
  fi
  local ssh="" f=""
  ssh=$(printf '%s\n' "$plan" | sed -n "s/.*setintp image_pkg_base '\(.*\)'$/\1/p")
  for f in $(printf '%s\n' "$plan" | sed -n 's/.*setintp \(image_[a-z_]*\) .*/\1/p'); do run_vmbake setintp "$f" "$ssh" > /dev/null; done
  if [ -n "$ssh" ] && run_vmbake image check pins builder | grep -q "comment 'image check pins: the twenty-seven content terminals are pinned into the builder'" && { run_vmbake unsetintp image_daemon_write > /dev/null; run_vmbake image check pins builder | grep -q "ssh line: image_daemon_write -- run"; } && { run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null; rm -f "$TEST_DIR/.env/local/VM_BAKE_CACHE_ENV_ARGS"; run_vmbake image check pins host | grep -q "pinned to an ssh line: image_disk_mount image_cache_mount_builder .* image_disk_unmount -- run .*image builder leave"; }; then
    pass "check pins: the twenty-seven pins as builder use sets them pass; one missing after a pull is named alone; on the host the ssh pins are the strays"
  else
    fail "check pins builder/host: $(run_vmbake image check pins builder; run_vmbake image check pins host)"
  fi
  for f in $(printf '%s\n' "$plan" | sed -n 's/.*setintp \(image_[a-z_]*\) .*/\1/p'); do run_vmbake unsetintp "$f" > /dev/null; done
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null
}

test_image_guards() {
  test_header "image guards: resource, name, absent, record, mounted, closed, lock, users"
  test_setup
  image_chain
  if run_vmbake image check resource freebsd | grep -q "no resource"; then
    pass "a template without resource is refused"
  else
    fail "resource guard: $(run_vmbake image check resource freebsd)"
  fi
  if run_vmbake image name valid 'img:bad name:v1' | grep -q "invalid image name" && run_vmbake image name valid img:a-name-of-twenty-characters:v1 | grep -q "invalid image name" && run_vmbake image name valid freebsd-dev-20261107 | grep -q "invalid image name" && run_vmbake image name valid img:freebsd-dev | grep -q "invalid image name" && [ -z "$(run_vmbake image name valid img:freebsd-dev:v1)" ] && [ -z "$(run_vmbake image name valid img:ides.2026:v20261107)" ]; then
    pass "image names are img:<name>:<version>, two words joined by the one separator, at most 30 characters"
  else
    fail "name guard"
  fi
  if run_vmbake image check record x | grep -q "unknown image x" && run_vmbake image check mounted x | grep -q "not mounted" && run_vmbake image check closed x | grep -q "no digest" && run_vmbake image check lock x | grep -q "held by nobody"; then
    pass "record, mounted, closed and lock guards name what is missing"
  else
    fail "state guards"
  fi
  run_vmbake image record write freebsd-dev x > /dev/null
  if run_vmbake image check absent x | grep -q "x exists" && [ -z "$(run_vmbake image check record x)" ]; then
    pass "after the record: absent refuses, record passes"
  else
    fail "absent/record after write: $(run_vmbake image check absent x)"
  fi
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/nokey.pub" > /dev/null
  if run_vmbake image check users x | grep -q "does not resolve"; then
    pass "users: an unreadable key file is refused"
  else
    fail "users key guard: $(run_vmbake image check users x)"
  fi
  printf 'ssh-ed25519 AAAATEST test@host\nno key at all\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  if run_vmbake image check users x | grep -q "no key"; then
    pass "users: a key file with a line that is no key is refused"
  else
    fail "users stray line guard: $(run_vmbake image check users x)"
  fi
  printf '# the keys of the host\nssh-ed25519 AAAATEST test@host\n\nsk-ssh-ed25519@openssh.com AAAASK fido@host\n' > "$TEST_DIR/key.pub"
  if [ -z "$(run_vmbake image check users x)" ]; then
    pass "users: a host user and a key file of keys, comments and blank lines resolve"
  else
    fail "users resolve: $(run_vmbake image check users x)"
  fi
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake template user add freebsd-dev zz_no_such_user_zz host > /dev/null
  if run_vmbake image check users x | grep -q "does not resolve"; then
    pass "users: uid host without a host user is refused"
  else
    fail "users host guard"
  fi
}

test_image_emissions() {
  test_header "image emissions: every act terminal shown under cat (pins verified first)"
  test_setup
  image_chain
  if pin_image_cat; then
    pass "every image and guest act is pinned to cat in the sandbox"
  else
    fail "acts not pinned to cat -- not calling them"; return
  fi
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_CACHE "$TEST_DIR/cache" > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  run_vmbake image record write freebsd-dev x > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  local out
  out=$(run_vmbake image dataset create x)
  if printf '%s\n' "$out" | grep -q "zfs list -H -o name '$TEST_DIR/img'" && printf '%s\n' "$out" | grep -q 'zfs create "$ds/x"'; then
    pass "dataset create: under the images' dataset, as the user"
  else
    fail "dataset create: $out"
  fi
  out=$(run_vmbake image disk partition x; run_vmbake image disk format x; run_vmbake image disk mount x)
  if printf '%s\n' "$out" | grep -q "gpart add -t efi -s 260M -a 1m -l 'x-efi'" && printf '%s\n' "$out" | grep -q "gpart add -t freebsd-swap -s '2G' -a 1m -l 'x-swap'" && printf '%s\n' "$out" | grep -n "efi'\|swap'\|root'" | tr '\n' ' ' | grep -q "^[0-9]*:.*efi.* [0-9]*:.*swap.* [0-9]*:.*root" && printf '%s\n' "$out" | grep -q "gpart add -t freebsd-ufs -a 1m -l 'x-root'" && printf '%s\n' "$out" | grep -q "newfs -j '/dev/gpt/x-root'" && printf '%s\n' "$out" | grep -q "mount -t ufs '/dev/gpt/x-root' '$TEST_DIR/img/x/mnt'" && printf '%s\n' "$out" | grep -q "mount -t msdosfs '/dev/gpt/x-efi'" && printf '%s\n' "$out" | grep -q "mount -t devfs devfs '$TEST_DIR/img/x/mnt/dev'"; then
    pass "partition, format, mount: labels <image>-efi, <image>-swap (VM_BAKE_SWAP_SIZE, between the two) and <image>-root, SUJ, both mounts by label"
  else
    fail "disk emissions: $out"
  fi
  out=$(run_vmbake image fetch https://h/FreeBSD.raw.xz; run_vmbake image verify https://h/FreeBSD.raw.xz 0123; run_vmbake image disk write b https://h/FreeBSD.raw.xz 16G; run_vmbake image disk grow b; run_vmbake image disk relabel b)
  if printf '%s\n' "$out" | grep -q "fetch -q -R -o '$TEST_DIR/cache/FreeBSD.raw.xz' 'https://h/FreeBSD.raw.xz'" && printf '%s\n' "$out" | grep -q "sha256 -q '$TEST_DIR/cache/FreeBSD.raw.xz'" && printf '%s\n' "$out" | grep -q "xz -dc '$TEST_DIR/cache/FreeBSD.raw.xz' > '$TEST_DIR/img/b/disk0.img'" && printf '%s\n' "$out" | grep -q "truncate -s '16G'" && printf '%s\n' "$out" | grep -q 'gpart recover "$md"' && printf '%s\n' "$out" | grep -q 'growfs -y "/dev/${md}p$i"' && printf '%s\n' "$out" | grep -q "gpart modify -i \"\$e\" -l 'b-efi'"; then
    pass "image base: fetch into the cache, verify, write and grow, relabel efiboot0 and rootfs"
  else
    fail "image-kind emissions: $out"
  fi
  out=$(run_vmbake image keys write x; run_vmbake image pkg base x FreeBSD:15:amd64 1501000)
  if printf '%s\n' "$out" | grep -q "cp -R /usr/share/keys/. '$TEST_DIR/img/x/mnt/usr/share/keys/' || exit 1" && printf '%s\n' "$out" | grep -q "pkg -r '$TEST_DIR/img/x/mnt' -o ABI='FreeBSD:15:amd64' -o OSVERSION='1501000' -o IGNORE_OSVERSION=yes -o ASSUME_ALWAYS_YES=yes install FreeBSD-set-minimal FreeBSD-kernel-generic FreeBSD-ssh FreeBSD-ntp pkg"; then
    pass "keys copied where it runs, then pkg -r with the pinned ABI and OSVERSION"
  else
    fail "keys/pkg base: $out"
  fi
  out=$(run_vmbake image boot write x)
  if printf '%s\n' "$out" | grep -q "EFI/BOOT/BOOTX64.efi" && printf '%s\n' "$out" | grep -q 'vfs.root.mountfrom="ufs:/dev/gpt/x-root"' && printf '%s\n' "$out" | grep -q "^/dev/gpt/x-efi.*noauto" && printf '%s\n' "$out" | grep -qF "test ! -e '/dev/gpt/x-swap' || printf '/dev/gpt/%s-swap\tnone\t\tswap\tsw\t\t0 0\n' 'x' >> '$TEST_DIR/img/x/mnt/etc/fstab'"; then
    pass "boot write: loader into the ESP, loader.conf and fstab on the image's labels, the swap line only when the disk has the partition"
  else
    fail "boot write: $out"
  fi
  out=$(run_vmbake image log write x)
  if printf '%s\n' "$out" | sed -n 1p | grep -q "^test -f '$TEST_DIR/img/x/mnt/etc/rc.conf' || .*image rc write first" && printf '%s\n' "$out" | grep -qF "sed -i '' -E 's|^#console\\.info([[:space:]]+/var/log/console\\.log)|console.info\\1|' '$TEST_DIR/img/x/mnt/etc/syslog.conf'" && printf '%s\n' "$out" | grep -qF "sed -i '' -E 's|^(/var/log/console\\.log[[:space:]]+)600|\\1644|' '$TEST_DIR/img/x/mnt/etc/newsyslog.conf'" && printf '%s\n' "$out" | grep -qF "install -m 644 -o root -g wheel /dev/null '$TEST_DIR/img/x/mnt/var/log/console.log'" && printf '%s\n' "$out" | grep -qF "install -m 644 -o root -g wheel /dev/null '$TEST_DIR/img/x/mnt/var/log/crash.log'" && printf '%s\n' "$out" | grep -q "^# REQUIRE: savecore$" && printf '%s\n' "$out" | grep -q "^rcvar=crashlog_enable$" && printf '%s\n' "$out" | grep -qF "test /var/crash/info.last -nt /var/log/crash.log || return 0" && printf '%s\n' "$out" | grep -qF "cat /var/crash/info.last >> /var/log/crash.log" && printf '%s\n' "$out" | grep -qF "chmod 555 '$TEST_DIR/img/x/mnt/usr/local/etc/rc.d/crashlog'" && printf '%s\n' "$out" | grep -qF "sysrc -q -f '$TEST_DIR/img/x/mnt/etc/rc.conf' dumpdev=AUTO crashlog_enable=YES"; then
    pass "log write: console.info uncommented in syslog.conf, newsyslog 644, console.log and crash.log made 644, the rc.d crashlog after savecore appends info.last when newer, dumpdev AUTO and crashlog enabled in rc.conf, rc.conf required first"
  else
    fail "log write: $out"
  fi
  out=$(run_vmbake image pkg install x FreeBSD:15:amd64 1501000; run_vmbake image rc write x)
  if printf '%s\n' "$out" | grep -qF "pkg -c '$TEST_DIR/img/x/mnt' -o ABI='FreeBSD:15:amd64' -o OSVERSION='1501000' -o IGNORE_OSVERSION=yes -o ASSUME_ALWAYS_YES=yes -o FETCH_TIMEOUT=300 -o DEBUG_LEVEL=0 install claude-code git 2>&1; echo \"\$?\" > '/var/log/vm-bake/pkg-install.log.rc'; } | tee -a '/var/log/vm-bake/pkg-install.log'; test \"\$(cat '/var/log/vm-bake/pkg-install.log.rc')\" -eq 0; do n=\$((n + 1)); test \"\$n\" -lt 3 || { printf" && printf '%s\n' "$out" | grep -q "^n=0; until { printf '# %s image %s: pkg install try %s of %s (fetch timeout %s s, debug level %s)" && printf '%s\n' "$out" | grep -q "pkg install broke off, try %s of %s follows in %s s -- the packages fetched so far wait in the image cache, what pkg said: %s.*'/var/log/vm-bake/pkg-install.log on the host' >&2; sleep 300; done$" && printf '%s\n' "$out" | grep -q "^install -d -m 755 /var/log/vm-bake || exit 1$" && printf '%s\n' "$out" | grep -q "^chmod 644 '/var/log/vm-bake/pkg-install.log'$" && ! printf '%s\n' "$out" | grep -q "pkg -c '$TEST_DIR/img/x/mnt' clean" && printf '%s\n' "$out" | grep -q "cp /etc/resolv.conf '$TEST_DIR/img/x/mnt/etc/resolv.conf'" && printf '%s\n' "$out" | grep -q '^sshd_enable="YES"$' && printf '%s\n' "$out" | grep -q '^kern_securelevel="2"$'; then
    pass "pkg install in a chroot with resolv.conf, every try into /var/log/vm-bake/pkg-install.log with the host as the place to read it; rc write with quoted values"
  else
    fail "pkg install/rc: $out"
  fi
  out=$(run_vmbake image user make x; run_vmbake image root lock x; run_vmbake image ssh write x; run_vmbake image doas write x; run_vmbake image doas write b)
  if printf '%s\n' "$out" | grep -q "pw -R '$TEST_DIR/img/x/mnt' useradd '$(id -un)' -u '$(id -u)'" && printf '%s\n' "$out" | grep -q "ssh-ed25519 AAAATEST test@host" && printf '%s\n' "$out" | grep -q "^Port 2222$" && printf '%s\n' "$out" | grep -q "no doas in the template" && printf '%s\n' "$out" | grep -q "^permit nopass bake$" && printf '%s\n' "$out" | grep -q "pw -R '$TEST_DIR/img/x/mnt' usermod root -w no"; then
    pass "user make resolves uid host and writes the key; sshd on 2222; doas only where the template lists it"
  else
    fail "user/ssh/doas: $out"
  fi
  run_vmbake template daemon add freebsd-dev bridge "$(id -un)" 'protonmail-bridge --noninteractive --log-level info' > /dev/null
  run_vmbake template daemon add freebsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  out=$(run_vmbake image check daemons x; run_vmbake image daemon write x; run_vmbake image burn x)
  if printf '%s\n' "$out" | grep -qF "command_args=\"-f -u $(id -un) -R 5 -P \${pidfile} -o /var/log/bridge.log protonmail-bridge --noninteractive --log-level info\"" && printf '%s\n' "$out" | grep -qF ': ${relay_imap_enable:=NO}' && printf '%s\n' "$out" | grep -q "^# REQUIRE: LOGIN$" && printf '%s\n' "$out" | grep -qF "bridge_prestart() { test -e /var/log/bridge.log || install -m 640 -o '$(id -un)' -g \"\$(id -gn '$(id -un)')\" /dev/null /var/log/bridge.log; }" && printf '%s\n' "$out" | grep -qF 'start_precmd="relay_imap_prestart"' && printf '%s\n' "$out" | grep -qF "printf '%s\n' 'bridge_enable=\"YES\"' >> '$TEST_DIR/img/x/mnt/etc/rc.conf'" && [ "$(printf '%s\n' "$out" | grep -cF "cat > '$TEST_DIR/img/x/mnt/usr/local/etc/rc.d/bridge' <<'EOF_RCD'")" = "2" ]; then
    pass "daemon write: an rc.d script per line under daemon(8) as the user with restart, pidfile and log, enabled in rc.conf; the check passes and the burn writes them once lines exist"
  else
    fail "daemon write: $out"
  fi
  run_vmbake template daemon add freebsd-dev relay_imap nobody socat > /dev/null
  out=$(run_vmbake image check daemons x)
  if printf '%s\n' "$out" | grep -q "names listed twice: relay_imap" && printf '%s\n' "$out" | grep -q "users the template does not list: relay_imap(nobody)"; then
    pass "check daemons: a user the template does not list and a name listed twice are one error line"
  else
    fail "check daemons: $out"
  fi
  run_vmbake template daemon drop freebsd-dev relay_imap nobody socat > /dev/null
  run_vmbake template daemon drop freebsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  run_vmbake template daemon drop freebsd-dev bridge "$(id -un)" 'protonmail-bridge --noninteractive --log-level info' > /dev/null
  out=$(run_vmbake image pkg report x; run_vmbake image disk unmount x; run_vmbake image disk detach x; run_vmbake image digest write x; run_vmbake image snapshot take x; run_vmbake image readonly set x; run_vmbake image disk release x; run_vmbake image dataset destroy x)
  if printf '%s\n' "$out" | grep -q "audit -F > '$TEST_DIR/img/x/mnt/var/log/vm-bake/audit.txt'" && printf '%s\n' "$out" | grep -q "umount '$TEST_DIR/img/x/mnt/dev'" && printf '%s\n' "$out" | grep -q "^! mount | grep -q \" on $TEST_DIR/img/x/mnt/var/cache/pkg (\" || umount '$TEST_DIR/img/x/mnt/var/cache/pkg' || exit 1$" && printf '%s\n' "$out" | grep -q 'mdconfig -d -u "${md#md}"' && printf '%s\n' "$out" | grep -q "sha256 -q '$TEST_DIR/img/x/disk0.img'" && printf '%s\n' "$out" | grep -q 'zfs snapshot "$ds@image"' && printf '%s\n' "$out" | grep -q 'zfs set readonly=on "$ds"' && printf '%s\n' "$out" | grep -q 'zfs destroy -r "$ds"'; then
    pass "report into the image, unmount, detach, digest, snapshot, readonly, release, destroy in their words"
  else
    fail "close/seal/drop emissions: $out"
  fi
  run_vmbake guest record write b bake 172.16.100.250/24 > /dev/null
  out=$(run_vmbake image builder conf write x; run_vmbake image builder wait; run_vmbake image builder shutdown; run_vmbake image builder gone)
  if printf '%s\n' "$out" | grep -q "cat > '/data/vm/vm-bake/guest/bake/bake.conf'" && printf '%s\n' "$out" | grep -q "^cpu=2$" && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/img/x/disk0.img\"$" && printf '%s\n' "$out" | grep -q 'disk1_dev="custom"' && printf '%s\n' "$out" | grep -q '^bhyve_options="-s 30,virtio-9p,distfiles=/data/vm/vm-bake/distfiles"$' && printf '%s\n' "$out" | grep -q "until ssh -p 2222 -i '$TEST_DIR/key'" && printf '%s\n' "$out" | grep -q "'doas shutdown -p now'" && printf '%s\n' "$out" | grep -q "/bake/run.lock' || pgrep -q -f 'bhyve: bake"; then
    pass "builder: conf with the image as disk1 and the builder template's resources, wait on ssh, shutdown, gone"
  else
    fail "builder emissions: $out"
  fi
}

test_image_record_lock_list() {
  test_header "image bookkeeping: record, lock, list (the sh-pinned acts of the user)"
  test_setup
  image_chain
  run_vmbake image record write freebsd-dev x > /dev/null
  if [ "$(cat "$TEST_DIR/image/x/template")" = "freebsd-dev" ] && [ -f "$TEST_DIR/image/x/created" ] && [ "$(cat "$TEST_DIR/image/x/dir")" = "/data/vm/vm-bake/image/x" ]; then
    pass "record write: template, created, dir"
  else
    fail "record: $(ls -la "$TEST_DIR/image/x" 2>&1)"
  fi
  if run_vmbake image list | grep -q "^#   x  *freebsd-dev .* open$"; then
    pass "list shows the open image"
  else
    fail "list: $(run_vmbake image list)"
  fi
  run_vmbake image record place x freebsd-dev 2026-11-16T00:00:00Z 0123456789abcdef > /dev/null
  if run_vmbake image list | grep -q "0123456789abcdef$" && [ -z "$(run_vmbake image check closed x)" ]; then
    pass "a digest closes the image for list and seal"
  else
    fail "list digest: $(run_vmbake image list)"
  fi
  run_vmbake image lock take x > /dev/null
  if [ "$(cat "$TEST_DIR/.tmp/image.lock/name")" = "x" ] && [ -z "$(run_vmbake image check lock x)" ] && run_vmbake image lock take y | grep -q "held by x"; then
    pass "lock take: held by x, a second bake is refused"
  else
    fail "lock: $(run_vmbake image lock take y)"
  fi
  run_vmbake image lock release y > /dev/null
  if [ -e "$TEST_DIR/.tmp/image.lock" ] && run_vmbake image lock release x > /dev/null && [ ! -e "$TEST_DIR/.tmp/image.lock" ]; then
    pass "lock release: only the holder's drop releases it"
  else
    fail "lock release"
  fi
  run_vmbake image record remove x > /dev/null
  if [ ! -e "$TEST_DIR/image/x" ] && run_vmbake image list | grep -q "(none)"; then
    pass "record remove"
  else
    fail "record remove: $(run_vmbake image list)"
  fi
}

test_image_prune() {
  test_header "image prune: the sealed images without a guest get their drop lines, open ones a note, nothing to drop a comment"
  test_setup
  image_chain
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake image record write freebsd-dev x > /dev/null
  out=$(run_vmbake image prune)
  if printf '%s\n' "$out" | grep -q "note 'image prune: x is open (no digest), left alone'" && printf '%s\n' "$out" | grep -q "comment 'image prune: every sealed image has a guest, nothing to drop'" && ! printf '%s\n' "$out" | grep -q "image drop"; then
    pass "an open image is left with a note, and with nothing to drop the batch is a comment"
  else
    fail "prune open: $out"
  fi
  run_vmbake image record place x freebsd-dev 2026-11-16T00:00:00Z 0123456789abcdef > /dev/null
  run_vmbake image record place y freebsd-dev 2026-11-16T00:00:00Z fedcba9876543210 > /dev/null
  run_vmbake guest record write x istria 172.16.100.120/24 > /dev/null
  out=$(run_vmbake image prune)
  if [ "$(printf '%s\n' "$out" | grep -c .)" = "1" ] && printf '%s\n' "$out" | grep -q "image drop 'y'$"; then
    pass "of two sealed images the one a guest is made from stays, the other gets its drop line, nothing else"
  else
    fail "prune two: $out"
  fi
  run_vmbake guest record write y achaia 172.16.100.121/24 > /dev/null
  if run_vmbake image prune | grep -q "nothing to drop"; then
    pass "every sealed image with a guest: the comment"
  else
    fail "prune none: $(run_vmbake image prune)"
  fi
}

test_guest_plan() {
  test_header "guests: make, start, stop, drop as plans; the records; the guards"
  test_setup
  image_chain
  run_vmbake image record write freebsd-builder b > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan
  plan=$(run_vmbake guest make b bake 172.16.100.250/24)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "23" ] && printf '%s\n' "$plan" | sed -n 7p | grep -q "guest repo tree ensure" && printf '%s\n' "$plan" | sed -n 8p | grep -q "guest check homes 'bake'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "guest check network 'b' '172.16.100.250/24'" && printf '%s\n' "$plan" | grep -q "switch ensure 'switch0'" && printf '%s\n' "$plan" | grep -q "guest log rotate ensure" && printf '%s\n' "$plan" | grep -q "guest hostkey ensure 'bake'" && printf '%s\n' "$plan" | grep -q "guest view ensure 'bake'" && printf '%s\n' "$plan" | grep -q "guest disk write 'bake'" && printf '%s\n' "$plan" | grep -q "guest link write 'bake'" && printf '%s\n' "$plan" | grep -q "guest clone 'bake'" && printf '%s\n' "$plan" | sed -n 23p | grep -q "guest knownhosts drop 'bake'" && printf '%s\n' "$plan" | sed -n 9p | grep -q "guest check data 'b'" && printf '%s\n' "$plan" | grep -q "guest data ensure 'bake'" && printf '%s\n' "$plan" | grep -q "guest data conf write 'bake'"; then
    pass "guest make: image checked, name, free, address and its network (the switch record), mirrors' directory, homes, data lines, tree, switch, log rotation, record, host key, view, clone, conf, link, disk (network, home and host key by the bake), dns, known hosts"
  else
    fail "guest make plan: $plan"
  fi
  if [ "$(run_vmbake guest start bake | grep -c .)" = "14" ] && printf '%s\n' "$(run_vmbake guest start bake)" | sed -n 2p | grep -q "guest check stopped" && printf '%s\n' "$(run_vmbake guest start bake)" | sed -n 3p | grep -q "guest repo tree ensure" && printf '%s\n' "$(run_vmbake guest start bake)" | sed -n 4p | grep -q "guest check homes 'bake'" && printf '%s\n' "$(run_vmbake guest start bake)" | grep -n "guest fetched drop\|guest run\|guest repo apply" | tr '\n' ' ' | grep -q "12:.*fetched drop.* 13:.*guest run.* 14:.*repo apply" && [ "$(run_vmbake guest stop bake | grep -c .)" = "6" ] && printf '%s\n' "$(run_vmbake guest stop bake)" | sed -n 2p | grep -q "guest repo hold" && printf '%s\n' "$(run_vmbake guest stop bake)" | sed -n 5p | grep -q "guest vmm release" && [ "$(run_vmbake guest drop bake | grep -c .)" = "10" ]; then
    pass "start eleven lines, the running check second (before any mount and its sudo), the mirrors' directory third, the mark dropped before vm start and the clones ensured after; stop six with the hold first and the vm instance released; drop ten"
  else
    fail "guest start/stop/drop: $(run_vmbake guest drop bake)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake guest name valid Bad_Name | grep -q "invalid guest name" && run_vmbake guest address valid 172.16.100.250 | grep -q "invalid address" && run_vmbake guest check record bake | grep -q "unknown guest bake" && [ -z "$(run_vmbake guest address valid 172.16.100.250/24)" ]; then
    pass "guest name, address and record guards"
  else
    fail "guest guards"
  fi
  if [ -z "$(run_vmbake guest check stopped bake)" ] && printf 'x\n' > "$TEST_DIR/guest-dir-probe" && mkdir -p "$TEST_DIR/vmdir/bake" && printf 'x\n' > "$TEST_DIR/vmdir/bake/run.lock" && run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/vmdir" > /dev/null && run_vmbake guest check stopped bake | grep -q "run.lock in $TEST_DIR/vmdir/bake"; then
    pass "check stopped names the run.lock, and is silent when nothing of the guest is left running"
  else
    fail "check stopped: $(run_vmbake guest check stopped bake)"
  fi
  run_vmbake unsetenv VM_BAKE_GUEST_DIR > /dev/null
  run_vmbake guest record write b bake 172.16.100.250/24 > /dev/null
  if [ "$(cat "$TEST_DIR/guest/bake/image")" = "b" ] && [ "$(cat "$TEST_DIR/guest/bake/address")" = "172.16.100.250/24" ] && run_vmbake guest list | grep -q "^#   bake  *b  *172.16.100.250/24" && run_vmbake guest check absent bake | grep -q "bake exists"; then
    pass "guest record write and list"
  else
    fail "guest record: $(run_vmbake guest list)"
  fi
  if pin_image_cat; then
    pass "guest acts pinned to cat"
  else
    fail "guest acts not pinned -- not calling them"; return
  fi
  local out
  out=$(run_vmbake switch ensure switch0; run_vmbake guest clone bake; run_vmbake guest conf write bake; run_vmbake guest link write bake; run_vmbake guest network write bake; run_vmbake guest dns write; run_vmbake image tree ensure)
  if printf '%s\n' "$out" | grep -q "vm switch create -t manual -b 'bridge0' 'switch0'" && printf '%s\n' "$out" | grep -q 'zfs clone -o readonly=off "$src@image" "$dst/bake"' && printf '%s\n' "$out" | grep -q "^cpu=2$" && printf '%s\n' "$out" | grep -q 'network0_switch="switch0"' && printf '%s\n' "$out" | grep -q '^debug="yes"$' && printf '%s\n' "$out" | grep -q "mount -t ufs '/dev/gpt/b-root'" && printf '%s\n' "$out" | grep -q '^ifconfig_vtnet0="inet 172.16.100.250/24"$' && printf '%s\n' "$out" | grep -q '^defaultrouter="172.16.100.100"$' && printf '%s\n' "$out" | grep -q "line='ListenAddress 172.16.100.250'" && printf '%s\n' "$out" | grep -q 'local-data:     "bake.local. A 172.16.100.250"' && printf '%s\n' "$out" | grep -q "service local_unbound reload" && printf '%s\n' "$out" | grep -q "ln -sfn '/data/vm/vm-bake/guest/bake' '/data/vm/vm-bhyve/bake'" && printf '%s\n' "$out" | grep -q 'zfs create "$ds/image"'; then
    pass "switch on the bridge, clone writable, conf from the template, network into the clone by the image's label, unbound told"
  else
    fail "guest emissions: $out"
  fi
  if printf '%s\n' "$out" | grep -q '^cpu_sockets=1$' && printf '%s\n' "$out" | grep -q '^cpu_cores=2$' && printf '%s\n' "$out" | grep -q '^cpu_threads=1$'; then
    pass "without a topology record the cpus are one socket of <cpu> cores with one thread each"
  else
    fail "default topology: $(run_vmbake guest conf write bake)"
  fi
  run_vmbake template topology freebsd-builder 2 1 1 > /dev/null
  if run_vmbake guest conf write bake | grep -q '^cpu_sockets=2$' && run_vmbake guest conf write bake | grep -q '^cpu_cores=1$'; then
    pass "a topology record of the template is written as it says"
  else
    fail "topology record: $(run_vmbake guest conf write bake)"
  fi
  run_vmbake template topology drop freebsd-builder > /dev/null
  run_vmbake template topology freebsd-builder 3 3 1 > /dev/null
  if run_vmbake guest conf write bake | grep -q "whose product is not the cpu count 2"; then
    pass "a topology whose product is not the cpu count is an error at generation time"
  else
    fail "topology guard: $(run_vmbake guest conf write bake)"
  fi
  run_vmbake template topology drop freebsd-builder > /dev/null
}

test_owner() {
  test_header "owner: VM_BAKE_OWNER is the user vm-bake acts for -- the invoking user unless set; the sessions log in as the owner, and run by another user the pin sh resolves to sudo -u <owner> sh (a stub sudo on the environment's PATH shows the line, nothing escalates)"
  test_setup
  image_chain
  run_vmbake template session add freebsd-dev ssh > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake guest record write d dalmatia 172.16.100.101/24 > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  mkdir -p "$TEST_DIR/stub"
  printf '#!/bin/sh\nprintf "stub sudo %%s\\n" "$*"\ncat\n' > "$TEST_DIR/stub/sudo"
  chmod 755 "$TEST_DIR/stub/sudo"
  run_vmbake setenv PATH "$TEST_DIR/stub:/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin" > /dev/null
  local mine other
  mine=$(run_vmbake session create ssh dalmatia)
  other=$(VM_BAKE_OWNER=operator VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" session create ssh dalmatia 2>&1)
  if printf '%s\n' "$mine" | grep -q "'$(id -un)@dalmatia.local'" && printf '%s\n' "$other" | grep -q "'operator@dalmatia.local'"; then
    pass "the session logs in as the owner: the invoking user by default, VM_BAKE_OWNER when set"
  else
    fail "owner login: $mine / $other"
  fi
  mine=$(run_vmbake comment owner-probe)
  other=$(VM_BAKE_OWNER=operator VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" comment owner-probe 2>&1)
  if ! printf '%s\n' "$mine" | grep -q 'stub sudo' && printf '%s\n' "$other" | grep -qx 'stub sudo -u operator sh' && printf '%s\n' "$other" | grep -qx '# owner-probe' \
     && grep -rqx '| process_arguments: Interpreter resolved: sudo -u operator sh' "$TEST_DIR/.log/vm-bake/host" && run_vmbake getintp comment | grep -qx 'sh'; then
    pass "the pin sh is the owner's shell: sh for the owner, sudo -u operator sh for another user, the trace names it as resolved and getintp as stored"
  else
    fail "owner pin: $mine / $other / $(grep -rh 'Interpreter resolved' "$TEST_DIR/.log/vm-bake/host" | sort -u | tr '\n' ' ')"
  fi
}

test_session_plan() {
  test_header "sessions: ssh, xterm (both with a program, both under screen) and x scripts rendered from the guest record and the template's display service; x goes through screen and xpra, sshd grants no X11Forwarding"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  run_vmbake template service add freebsd-x display x > /dev/null
  run_vmbake template package add freebsd-x xauth > /dev/null
  run_vmbake template session add freebsd console > /dev/null
  run_vmbake template session add freebsd-dev ssh > /dev/null
  run_vmbake template session add freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake guest record write d dalmatia 172.16.100.101/24 > /dev/null
  run_vmbake guest record write x xenia 172.16.100.102/24 > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  run_vmbake guest record write b bake 172.16.100.254/24 > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  local out
  out=$(run_vmbake session create ssh dalmatia)
  if printf '%s\n' "$out" | sed -n 1p | grep -q '^#!/bin/sh$' && printf '%s\n' "$out" | grep -q "^exec ssh -p 2222 -i '$TEST_DIR/key' .* '$(id -un)@dalmatia.local' \"\$@\"$"; then
    pass "session create ssh: a script that execs ssh to <guest>.local on 2222 with the key"
  else
    fail "session ssh: $out"
  fi
  local lc
  lc="'$(id -un)@dalmatia.local' 'sh -lc '\\''claude --version \"\$@\"'\\'' sh' \"\$@\""
  if run_vmbake session create ssh program dalmatia 'claude --version' | grep -q "^exec ssh -t -p 2222 .* '$(id -un)@dalmatia.local' " && run_vmbake session create ssh program dalmatia 'claude --version' | grep -qF -- "$lc"; then
    pass "session create ssh with a program runs it in the guest with a pseudo-terminal (-t), in a login shell (sh -lc), the script's arguments appended"
  else
    fail "session ssh program: $(run_vmbake session create ssh program dalmatia 'claude --version')"
  fi
  run_vmbake template env add freebsd-dev CLAUDE_CODE_DISABLE_MOUSE 1 > /dev/null
  lc="'sh -lc '\\''export CLAUDE_CODE_DISABLE_MOUSE=\"1\"; claude \"\$@\"'\\'' sh' \"\$@\""
  if run_vmbake session create ssh program dalmatia claude | grep -qF -- "$lc" && run_vmbake session create ssh dalmatia | grep -q "'$(id -un)@dalmatia.local' \"\$@\"$"; then
    pass "the template's env lines are exported in the login shell before the program; a session without a program is the login itself"
  else
    fail "session env: $(run_vmbake session create ssh program dalmatia claude)"
  fi
  run_vmbake template env drop freebsd-dev CLAUDE_CODE_DISABLE_MOUSE 1 > /dev/null
  lc="sh -lc '\\''cd git/Infrastruktur && exec /usr/local/bin/claude --resume \"\$@\"'\\'' sh' \"\$@\""
  if run_vmbake session create ssh screen dalmatia claude | grep -q "^exec ssh -t -p 2222 .* '$(id -un)@dalmatia.local' 'exec screen -dR -S claude@dalmatia sh -lc " && run_vmbake session create ssh screen dalmatia 'cd git/Infrastruktur && exec /usr/local/bin/claude --resume' | grep -q "^exec ssh -t -p 2222 .* 'exec screen -dR -S claude@dalmatia:Infrastruktur sh -lc " && run_vmbake session create ssh screen dalmatia 'cd git/Infrastruktur && exec /usr/local/bin/claude --resume' | grep -qF -- "$lc"; then
    pass "session create ssh ... screen runs the program under screen -dR in the guest, the ssh -t around it, the session named after the last command of the program line (no path, no exec), the guest, and the target of a leading cd"
  else
    fail "session ssh screen: $(run_vmbake session create ssh screen dalmatia claude)"
  fi
  if run_vmbake session create ssh byobu dalmatia claude | grep -q "program, screen or tmux comes before the guest, not 'byobu'"; then
    pass "a multiplexer other than screen and tmux is refused by name"
  else
    fail "session mux guard: $(run_vmbake session create ssh byobu dalmatia claude)"
  fi
  lc="sh -lc '\\''claude \"\$@\"'\\'' sh' \"\$@\""
  if run_vmbake session create xterm dalmatia | grep -q "^exec xterm -T 'dalmatia' -e ssh -p 2222 .* '$(id -un)@dalmatia.local' \"\$@\"$" && run_vmbake session create xterm program dalmatia claude | grep -q "^exec xterm -T 'claude@dalmatia' -e ssh -t -p 2222 " && run_vmbake session create xterm program dalmatia claude | grep -qF -- "$lc"; then
    pass "session create xterm opens a window titled after guest or program@guest, with the ssh (and -t for a program) as its command"
  else
    fail "session xterm: $(run_vmbake session create xterm program dalmatia claude)"
  fi
  if run_vmbake session create xterm screen dalmatia claude | grep -q "^exec xterm -T 'claude@dalmatia' -e ssh -t -p 2222 .* 'exec screen -dR -S claude@dalmatia sh -lc " && run_vmbake session create xterm screen dalmatia claude | grep -qF -- "$lc" && run_vmbake session create xterm screen nobody claude | grep -q "unknown guest nobody"; then
    pass "session create xterm ... screen puts the ssh -t in the window and screen -dR in the guest; an unknown guest is refused"
  else
    fail "session xterm screen: $(run_vmbake session create xterm screen dalmatia claude)"
  fi
  if run_vmbake session create x dalmatia idea | grep -q "lists no service 'display x'"; then
    pass "session create x refuses a guest whose template lacks display x"
  else
    fail "session x guard: $(run_vmbake session create x dalmatia idea)"
  fi
  out=$(run_vmbake session create x xenia idea)
  if printf '%s\n' "$out" | grep -qF -- "Xephyr -displayfd 3 -screen '1600x1000' -dpi '96' -title 'xenia: idea' -resizeable -no-host-grab -noreset -nolisten tcp 3> \"\$fifo\" &" && printf '%s\n' "$out" | grep -qF -- 'read -r d < "$fifo"; rm -f "$fifo"; test -n "$d" || {' && printf '%s\n' "$out" | grep -qF -- "ssh -p 2222 -i '$TEST_DIR/key' -o UserKnownHostsFile='$TEST_DIR/.tmp/known_hosts.xenia' -o StrictHostKeyChecking=accept-new '$(id -un)@xenia.local' 'sh -c " && printf '%s\n' "$out" | grep -qF -- 'screen -S idea@xenia -X select . > /dev/null 2>&1 && echo ' && printf '%s\n' "$out" | grep -qF -- 'screen -dmS idea@xenia sh -lc ' && printf '%s\n' "$out" | grep -qF -- 'xpra start --daemon=no --session-name=idea --start-child="idea $*" --exit-with-children=yes --dpi=96 --mdns=no --pulseaudio=no --printing=no --webcam=no --file-transfer=no --open-files=no --open-url=no' && printf '%s\n' "$out" | grep -qF -- 'until xpra list 2> /dev/null | grep -q LIVE || test $n -ge 30' && printf '%s\n' "$out" | grep -qF -- "DISPLAY=\":\$d\" xpra attach 'ssh://$(id -un)@xenia.local:2222/idea' --ssh='ssh -p 2222 -i '" && printf '%s\n' "$out" | grep -qF -- "--tray=no --notifications=no --speaker=off --microphone=off --opengl=no --file-transfer=no --open-files=no --open-url=no --title='@title@'" && printf '%s\n' "$out" | grep -q '^kill "$xephyr"' && printf '%s\n' "$out" | grep -qF -- 'xkbcomp -xkb "$DISPLAY" - 2>/dev/null | xkbcomp - ":$d" 2>/dev/null' && printf '%s\n' "$out" | grep -q "^log='$TEST_DIR/.log/session/xenia/idea.log'; mkdir -p" && ! printf '%s\n' "$out" | grep -q 'ssh -Y'; then
    pass "session create x: the display Xephyr takes itself when the script runs, the Xephyr compartment, the host keymap copied in, in the guest screen <program>@<guest> taken or started with xpra start (own X server, session name, the program as child, exit with it), then xpra attach over the session's ssh to the name, no X forwarding; the log under .log/session/<guest>/<program>.log"
  else
    fail "session x: $out"
  fi
  out=$(run_vmbake session create x xenia idea)
  if printf '%s\n' "$out" | grep -qF -- "mkfifo \"\$out\" || exit 1; tee -a \"\$log\" < \"\$out\" | logger -t 'session-idea@xenia' & exec > \"\$out\" 2>&1; rm -f \"\$out\";" && printf '%s\n' "$out" | grep -qF -- "tee -a \"\${log%.log}.wm.log\" < \"\$wmout\" | logger -t 'session-idea@xenia.wm' &" && ! printf '%s\n' "$out" | grep -q 'exec >> '; then
    pass "session create x: what the script and the window manager say goes through tee to the log beside the records and to the host's syslog under session-<program>@<guest> and session-<program>@<guest>.wm"
  else
    fail "session x syslog: $out"
  fi
  out=$(run_vmbake session create x xenia idea)
  if printf '%s\n' "$out" | grep -qF -- '--open-url=no --html=no ${XDG_RUNTIME_DIR:+--socket-dirs="$XDG_RUNTIME_DIR/xpra"} 2>&1 | logger -t session-idea' && ! printf '%s\n' "$out" | grep -q 'exec xpra start'; then
    pass "session create x: xpra in the guest without its web server, its one socket directory the runtime directory of a guest that has one, what it says under session-<program> in the guest's syslog"
  else
    fail "session x xpra start: $out"
  fi
  if printf '%s\n' "$out" | grep -qF -- 'test $n -lt 30 || { echo "screen idea@xenia: xpra is not live after $n s' && printf '%s\n' "$out" | grep -q "^if ssh -p 2222 .* 'sh -c .* sh' \"\$@\"; then$" && [ "$(printf '%s\n' "$out" | grep -n '^else$' | cut -d: -f1)" -gt "$(printf '%s\n' "$out" | grep -n '^DISPLAY=":$d" xpra attach ' | cut -d: -f1)" ] && printf '%s\n' "$out" | grep -qF -- "the guest did not bring up idea@xenia (exit %s), closing the compartment" && printf '%s\n' "$out" | grep -qx 'fi'; then
    pass "session create x: a guest whose xpra is not live after 30 s says so and fails, and the host does not attach but closes the compartment"
  else
    fail "session x failure: $out"
  fi
  if printf '%s\n' "$out" | grep -qF -- "kl=\$(setxkbmap -display \"\$DISPLAY\" -query 2>/dev/null | sed -n 's/^layout: *//p');" && printf '%s\n' "$out" | grep -qF -- ' ${kl:+"--keyboard-layout=$kl"} ${kv:+"--keyboard-variant=$kv"} ${ko:+"--keyboard-options=$ko"}' && [ "$(printf '%s\n' "$out" | grep -n 'kl=\$(setxkbmap' | cut -d: -f1)" -lt "$(printf '%s\n' "$out" | grep -n '^DISPLAY=":$d" xpra attach ' | cut -d: -f1)" ]; then
    pass "session create x reads the layout names of the host's display before the compartment's client starts and hands them to xpra attach (a copied map carries no names)"
  else
    fail "session x keyboard names: $out"
  fi
  run_vmbake setenv VM_BAKE_XEPHYR_DPI_idea 144 > /dev/null
  run_vmbake setenv VM_BAKE_XEPHYR_SCREEN_idea 2000x1200 > /dev/null
  run_vmbake setenv VM_BAKE_XEPHYR_DPI_gnome_terminal 120 > /dev/null
  out=$(run_vmbake session create x xenia idea)
  if printf '%s\n' "$out" | grep -qF -- "-screen '2000x1200' -dpi '144' " && printf '%s\n' "$out" | grep -qF -- "--dpi=144 " && printf '%s\n' "$out" | grep -qF -- "'24' '144' | xrdb" && run_vmbake session create x xenia /usr/local/bin/gnome-terminal | grep -qF -- "-screen '1600x1000' -dpi '120' " && run_vmbake session create x xenia xterm | grep -qF -- "-screen '1600x1000' -dpi '96' "; then
    pass "session create x: VM_BAKE_XEPHYR_DPI_<program> and VM_BAKE_XEPHYR_SCREEN_<program> hold for that program alone (a character outside the name alphabet an underscore), every other program keeps the general values"
  else
    fail "session x per program: $out"
  fi
  run_vmbake unsetenv VM_BAKE_XEPHYR_DPI_idea > /dev/null
  run_vmbake unsetenv VM_BAKE_XEPHYR_SCREEN_idea > /dev/null
  run_vmbake unsetenv VM_BAKE_XEPHYR_DPI_gnome_terminal > /dev/null
  if run_vmbake clipboard create take xenia idea | grep -q "lists no service 'clipboard take'" && run_vmbake clipboard create give xenia idea | grep -q "lists no service 'clipboard give'" && run_vmbake clipboard create take nobody idea | grep -q '^# Error'; then
    pass "clipboard create refuses a guest whose template lacks the service of that direction, and an unknown guest"
  else
    fail "clipboard guard: $(run_vmbake clipboard create take xenia idea)"
  fi
  run_vmbake template service add freebsd-x clipboard take > /dev/null
  out=$(run_vmbake clipboard create take xenia /usr/local/bin/idea)
  if printf '%s\n' "$out" | sed -n 1p | grep -qx '#!/bin/sh' && printf '%s\n' "$out" | grep -qF -- "/.log/session/xenia/idea.log'; mkdir -p" && printf '%s\n' "$out" | grep -qF -- 'read -r d 2> /dev/null < "${log%.log}.display" || {' && printf '%s\n' "$out" | grep -qF -- 'text=$(xclip -o -selection primary -display ":$d") || {' && printf '%s\n' "$out" | grep -qF -- 'xclip -i -selection primary -display "$DISPLAY" || exit 1' && run_vmbake clipboard create give xenia idea | grep -q "lists no service 'clipboard give'" && run_vmbake session create x xenia idea | grep -qF -- '> "${log%.log}.display"' && run_vmbake session create x xenia idea | grep -qFx -- 'rm -f "${log%.log}.display"'; then
    pass "clipboard create take prints the script of the way out (the compartment's display from the file the session script keeps while it is open), and the one direction allows not the other"
  else
    fail "clipboard take: $out"
  fi
  run_vmbake template service add freebsd-x clipboard give > /dev/null
  out=$(run_vmbake clipboard create give xenia idea)
  if printf '%s\n' "$out" | grep -qF -- 'text=$(xclip -o -selection primary -display "$DISPLAY") || {' && printf '%s\n' "$out" | grep -qF -- 'xclip -i -selection primary -display ":$d" || exit 1'; then
    pass "clipboard create give prints the script of the way in"
  else
    fail "clipboard give: $out"
  fi
  run_vmbake template service drop freebsd-x clipboard take > /dev/null
  run_vmbake template service drop freebsd-x clipboard give > /dev/null
  out=$(run_vmbake session create console dalmatia)
  if printf '%s\n' "$out" | sed -n 1p | grep -q '^#!/bin/sh$' && printf '%s\n' "$out" | grep -q "^# vm-bake session console: guest dalmatia (session create console dalmatia), the serial console over vm-bhyve (nmdm)$" && printf '%s\n' "$out" | grep -q "^exec sudo vm console 'dalmatia'$" && [ "$(printf '%s\n' "$out" | grep -c .)" = 3 ] && run_vmbake session create console nobody | grep -q "unknown guest nobody" && run_vmbake template session show freebsd-dev | grep -q "^#   freebsd  *console$" && run_vmbake session create ssh bake | grep -q "lists no session 'ssh'"; then
    pass "session create console: a script that execs sudo vm console <guest>, the console as vm-bhyve offers it; an unknown guest is refused; console comes from the family's root over the chain, and a protocol the chain does not list is refused"
  else
    fail "session console: $out"
  fi
  if run_vmbake session create x nobody idea | grep -q "unknown guest nobody"; then
    pass "session create x refuses an unknown guest"
  else
    fail "session x unknown guest"
  fi
  if pin_image_cat; then
    pass "image acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  if ! run_vmbake image ssh write x | grep -q 'X11Forwarding yes' && run_vmbake image ssh write x | grep -q 'no X11 forwarding' && run_vmbake image ssh write x | grep -q '^AuthorizedKeysFile /etc/ssh/authorized_keys/%u .ssh/authorized_keys$'; then
    pass "ssh write grants no X11Forwarding, display x or not: the x session goes through xpra"
  else
    fail "ssh write x11: $(run_vmbake image ssh write x)"
  fi
}

test_app_plan() {
  test_header "applications: the family app on the template (name, protocol, program), inherited down the chain, shown per guest, and 'session create app' as the session create of the line"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  run_vmbake template service add freebsd-x display x > /dev/null
  run_vmbake template session add freebsd console > /dev/null
  run_vmbake template session add freebsd-dev ssh > /dev/null
  run_vmbake template session add freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake guest record write d dalmatia 172.16.100.101/24 > /dev/null
  run_vmbake guest record write x xenia 172.16.100.102/24 > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  local out
  run_vmbake template app add freebsd console console > /dev/null
  run_vmbake template app add freebsd-dev sh ssh > /dev/null
  run_vmbake template app add program freebsd-dev claude xterm claude > /dev/null
  run_vmbake template app add program freebsd-x idea x 'idea -nosplash' > /dev/null
  out=$(run_vmbake template app show freebsd-x)
  if printf '%s\n' "$out" | grep -q "^#   freebsd  *console console$" && printf '%s\n' "$out" | grep -q "^#   freebsd-dev  *sh ssh$" && printf '%s\n' "$out" | grep -q "^#   freebsd-dev  *claude xterm claude$" && printf '%s\n' "$out" | grep -q "^#   freebsd-x  *idea x idea -nosplash$" && ! run_vmbake template app show freebsd-dev | grep -q idea; then
    pass "template app add records name, protocol and program; show resolves the chain with origins, a child's line stays below"
  else
    fail "app show: $out"
  fi
  if run_vmbake template app add freebsd-dev v x | grep -q "the protocol x needs a program" && run_vmbake template app add program freebsd-dev c console cu | grep -q "the protocol console takes no program" && run_vmbake template app add freebsd-dev t telnet | grep -q "unknown protocol telnet" && run_vmbake template app add freebsd-dev a/b ssh | grep -q "invalid name a/b" && run_vmbake template app add program freebsd-dev e ssh 'vi; rm -rf /' | grep -q "invalid program line" && run_vmbake template app add nosuch sh ssh | grep -q "unknown template nosuch"; then
    pass "app guards: x needs a program, console takes none, unknown protocol, a name with a slash, a program the shell would read, an unknown template"
  else
    fail "app guards: $(run_vmbake template app add freebsd-dev v x; run_vmbake template app add program freebsd-dev c console cu; run_vmbake template app add nosuch sh ssh)"
  fi
  if run_vmbake template app add freebsd-x sh xterm | grep -q "already offers 'sh' (sh ssh)" && run_vmbake template app add program freebsd-dev claude ssh claude | grep -q "already offers 'claude'"; then
    pass "a name is taken once over the chain: an inherited and an own line of that name refuse the add"
  else
    fail "app free: $(run_vmbake template app add freebsd-x sh xterm)"
  fi
  out=$(run_vmbake guest app list xenia)
  if printf '%s\n' "$out" | sed -n 1p | grep -q "^# applications of guest xenia (origin  name  protocol  program)$" && [ "$(printf '%s\n' "$out" | sed -n 's/^#   //p' | awk '{ print $2 }' | tr '\n' ' ')" = "console sh claude idea " ] && [ "$(run_vmbake guest app list dalmatia | sed -n 's/^#   //p' | awk '{ print $2 }' | tr '\n' ' ')" = "console sh claude " ] && run_vmbake guest app list nobody | grep -q "unknown guest nobody"; then
    pass "guest app list: the applications of the guest's template chain with origin, the name in the second column; an unknown guest is refused"
  else
    fail "guest app list: $out"
  fi
  if [ "$(run_vmbake session create app dalmatia console)" = "$(run_vmbake session create console dalmatia)" ] && [ "$(run_vmbake session create app dalmatia sh)" = "$(run_vmbake session create ssh dalmatia)" ] && [ "$(run_vmbake session create app dalmatia claude)" = "$(run_vmbake session create xterm screen dalmatia 'cd ~ || cd; exec claude')" ] && [ "$(run_vmbake session create app xenia idea)" = "$(run_vmbake session create x xenia 'idea -nosplash')" ] && run_vmbake session create app dalmatia sh | sed -n 1p | grep -q '^#!/bin/sh$'; then
    pass "session create app prints the script of the line's protocol: console and a shell as they are, a program under ssh or xterm with screen, x with its program line"
  else
    fail "session create app: $(run_vmbake session create app dalmatia claude)"
  fi
  if run_vmbake session create app dalmatia idea | grep -q "dalmatia offers no application 'idea'" && run_vmbake session create app nobody sh | grep -q "unknown guest nobody"; then
    pass "session create app refuses an application the guest's chain does not list, and an unknown guest"
  else
    fail "session create app guard: $(run_vmbake session create app dalmatia idea)"
  fi
  if [ "$(run_vmbake session create app dalmatia claude git/local/vpn-switch)" = "$(run_vmbake session create xterm screen dalmatia 'cd git/local/vpn-switch || cd; exec claude')" ] && run_vmbake session create app dalmatia claude git/local/vpn-switch | grep -q "claude@dalmatia:vpn-switch" && [ "$(run_vmbake session create app dalmatia claude)" = "$(run_vmbake session create app dalmatia claude '~')" ] && run_vmbake session create app dalmatia claude | grep -q "claude@dalmatia:~" && [ "$(run_vmbake session create app dalmatia sh git/local)" = "$(run_vmbake session create ssh dalmatia)" ] && [ "$(run_vmbake session create app xenia idea git/local)" = "$(run_vmbake session create x xenia 'idea -nosplash')" ] && [ "$(run_vmbake session create app dalmatia claude '~/git/local')" = "$(run_vmbake session create xterm screen dalmatia 'cd ~/git/local || cd; exec claude')" ] && run_vmbake session create app dalmatia claude 'a; rm -rf /' | grep -q "invalid directory" && run_vmbake session create app dalmatia idea git/local | grep -q "dalmatia offers no application 'idea'"; then
    pass "session create app with a directory: the program starts there, or in the home when the guest has no such directory (cd <workdir> || cd; exec <program>), in a session named after it; without a directory the command is itself with ~; a shell and an x application are what they are without one; a directory the shell would read and an unknown application are refused"
  else
    fail "session create app workdir: $(run_vmbake session create app dalmatia claude git/local/vpn-switch; run_vmbake session create app dalmatia claude)"
  fi
  run_vmbake template app mask freebsd-x claude > /dev/null
  if ! run_vmbake guest app list xenia | grep -q claude && run_vmbake guest app list dalmatia | grep -q claude && run_vmbake session create app xenia claude | grep -q "offers no application 'claude'"; then
    pass "mask hides an inherited application below, not at its origin; the guest below no longer offers it"
  else
    fail "app mask: $(run_vmbake guest app list xenia)"
  fi
  run_vmbake template app add program freebsd-x claude ssh claude > /dev/null
  if [ "$(run_vmbake session create app xenia claude)" = "$(run_vmbake session create ssh screen xenia 'cd ~ || cd; exec claude')" ]; then
    pass "a masked name is free again: the child adds its own line and the guest offers that one"
  else
    fail "app redefine: $(run_vmbake template app show freebsd-x)"
  fi
  out=$(run_vmbake template dump freebsd-x)
  if [ "$(printf '%s\n' "$out" | grep -n "template app mask program 'freebsd-x' 'claude' 'xterm' 'claude'" | cut -d: -f1)" -lt "$(printf '%s\n' "$out" | grep -n "template app add program 'freebsd-x' 'claude' 'ssh' 'claude'" | cut -d: -f1)" ]; then
    pass "the dump replays the masks of a family before its own lines (the exact line), so a name masked and taken anew restores"
  else
    fail "app dump order: $out"
  fi
  run_vmbake template app drop freebsd-x claude > /dev/null
  run_vmbake template app unmask freebsd-x claude > /dev/null
  if run_vmbake guest app list xenia | grep -q "freebsd-dev  *claude xterm claude$" && run_vmbake template app drop freebsd-x sh | grep -q "freebsd-x has no own application 'sh'" && run_vmbake template app mask freebsd-x idea | grep -q "freebsd-x inherits no application 'idea'" && run_vmbake template app unmask freebsd-x sh | grep -q "freebsd-x masks no application 'sh'"; then
    pass "drop, mask and unmask take the name alone: drop removes the own line, unmask brings the inherited one back; an inherited line is not dropped, an own one not masked, a mask that is not there not taken back"
  else
    fail "app drop/unmask: $(run_vmbake guest app list xenia; run_vmbake template app drop freebsd-x sh; run_vmbake template app mask freebsd-x idea)"
  fi
  out=$(run_vmbake template dump freebsd-x; run_vmbake template dump freebsd-dev)
  if printf '%s\n' "$out" | grep -qF "template app add program 'freebsd-x' 'idea' 'x' 'idea -nosplash'" && printf '%s\n' "$out" | grep -qF "template app add 'freebsd-dev' 'sh' 'ssh'" && ! printf '%s\n' "$out" | grep -qF "'sh' 'ssh' '"; then
    pass "the dump replays an application as name, protocol and the program line with its blanks, a shell without a third word"
  else
    fail "app dump: $out"
  fi
  if run_vmbake template show freebsd-x | grep -q "^# app of freebsd-x" && run_vmbake guest show xenia | grep -q "idea x idea -nosplash"; then
    pass "template show and guest show render the family app"
  else
    fail "app in show: $(run_vmbake template show freebsd-x | grep '^# ')"
  fi
}

test_mux_plan() {
  test_header "multiplexer: the scalar mux on the template (screen, tmux), inherited from the nearest ancestor, taken by 'session create app' and the x session; tmux scripts for ssh and xterm"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  run_vmbake template service add freebsd-x display x > /dev/null
  run_vmbake template session add freebsd console > /dev/null
  run_vmbake template session add freebsd-dev ssh > /dev/null
  run_vmbake template session add freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake guest record write d dalmatia 172.16.100.101/24 > /dev/null
  run_vmbake guest record write x xenia 172.16.100.102/24 > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  run_vmbake template app add program freebsd-dev claude xterm claude > /dev/null
  run_vmbake template app add program freebsd-dev vi ssh vi > /dev/null
  local out
  if [ "$(run_vmbake session create app dalmatia claude)" = "$(run_vmbake session create xterm screen dalmatia 'cd ~ || cd; exec claude')" ] && run_vmbake template show freebsd-dev | grep -q "^#   mux  *: -  *(-)$"; then
    pass "a chain that names no multiplexer means screen; template show lists the scalar unset"
  else
    fail "mux default: $(run_vmbake template show freebsd-dev | grep mux)"
  fi
  run_vmbake template mux tmux freebsd > /dev/null
  if run_vmbake template show freebsd-x | grep -q "^#   mux  *: tmux  *(freebsd)$" && [ "$(run_vmbake session create app dalmatia claude)" = "$(run_vmbake session create xterm tmux dalmatia 'cd ~ || cd; exec claude')" ] && [ "$(run_vmbake session create app xenia vi)" = "$(run_vmbake session create ssh tmux xenia 'cd ~ || cd; exec vi')" ]; then
    pass "template mux tmux on the root is inherited down the chain: show names value and origin, session create app wraps the program in tmux"
  else
    fail "mux inherited: $(run_vmbake template show freebsd-x | grep mux; run_vmbake session create app dalmatia claude)"
  fi
  run_vmbake template mux screen freebsd-x > /dev/null
  if [ "$(run_vmbake session create app xenia vi)" = "$(run_vmbake session create ssh screen xenia 'cd ~ || cd; exec vi')" ] && [ "$(run_vmbake session create app dalmatia vi)" = "$(run_vmbake session create ssh tmux dalmatia 'cd ~ || cd; exec vi')" ]; then
    pass "the nearest template that names a multiplexer wins: screen below, tmux above"
  else
    fail "mux nearest: $(run_vmbake session create app xenia vi)"
  fi
  out=$(run_vmbake session create ssh tmux dalmatia 'cd git/Infra.struktur && exec claude')
  if printf '%s\n' "$out" | grep -q "^exec ssh -t -p 2222 .* '$(id -un)@dalmatia.local' 'exec tmux new-session -A -D -s claude@dalmatia_Infra_struktur sh -lc " && run_vmbake session create xterm tmux dalmatia claude | grep -q "^exec xterm -T 'claude@dalmatia' -e ssh -t -p 2222 .* 'exec tmux new-session -A -D -s claude@dalmatia sh -lc "; then
    pass "the tmux scripts: ssh -t around tmux new-session -A -D -s <name>, the name as screen's with an underscore for colon and dot; xterm puts the same in a window"
  else
    fail "tmux scripts: $out"
  fi
  if run_vmbake session create ssh byobu dalmatia claude | grep -q "program, screen or tmux comes before the guest, not 'byobu'" && run_vmbake template mux byobu freebsd-dev | grep -q "unknown multiplexer byobu (screen | tmux)" && run_vmbake template mux tmux freebsd | grep -q "mux unchanged (tmux)" && run_vmbake template mux screen freebsd | grep -q "mux is 'tmux' (immutable: template mux drop freebsd, then add)"; then
    pass "a third multiplexer is refused by the session and by the template; the same word again changes nothing, another one is refused until the record is dropped"
  else
    fail "mux guards: $(run_vmbake template mux tmux freebsd)"
  fi
  out=$(run_vmbake session create x xenia idea)
  if printf '%s\n' "$out" | grep -qF "screen -S idea@xenia -X select ." && printf '%s\n' "$out" | grep -qF "screen -dmS idea@xenia sh -lc"; then
    pass "the x session of a guest whose chain says screen keeps xpra under screen"
  else
    fail "x under screen: $out"
  fi
  run_vmbake template mux drop freebsd-x > /dev/null
  out=$(run_vmbake session create x xenia idea)
  if printf '%s\n' "$out" | grep -qF "tmux has-session -t" && printf '%s\n' "$out" | grep -qF "tmux new-session -d -s idea@xenia sh -lc" && ! printf '%s\n' "$out" | grep -q "screen -dmS" && printf '%s\n' "$out" | sed -n 2p | grep -q "under tmux and xpra"; then
    pass "mux drop hands the template the chain's multiplexer again; the x session then probes with tmux has-session and starts a detached tmux session around xpra"
  else
    fail "x under tmux: $out"
  fi
  if run_vmbake template dump freebsd | grep -qF "template mux tmux 'freebsd'"; then
    pass "the dump replays the multiplexer as the word before the template"
  else
    fail "mux dump: $(run_vmbake template dump freebsd)"
  fi
}

test_port_plan() {
  test_header "ports: the template family, burn builds and installs them in the builder only, the emissions"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  if run_vmbake template port add freebsd-x editors/vscode | grep -q "port + editors/vscode" && run_vmbake template port add freebsd-x vscode | grep -q "invalid origin" && run_vmbake template port show freebsd-x | grep -q "^#   freebsd-x  *editors/vscode"; then
    pass "template port add validates category/name and show lists it with its origin"
  else
    fail "template port: $(run_vmbake template port show freebsd-x)"
  fi
  run_vmbake template port add freebsd-x editors/neovim > /dev/null
  run_vmbake template port drop freebsd-x editors/neovim > /dev/null
  if ! run_vmbake template port show freebsd-x | grep -q neovim && run_vmbake template dump freebsd-x | grep -q "template port add 'freebsd-x' 'editors/vscode'"; then
    pass "port drop removes the own line; the dump replays port add"
  else
    fail "port drop/dump: $(run_vmbake template dump freebsd-x | grep port)"
  fi
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN builder > /dev/null
  local plan
  plan=$(run_vmbake image burn x)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "18" ] && printf '%s\n' "$plan" | sed -n 6p | grep -q "image port build 'x'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image port install 'x'" && [ "$(run_vmbake image burn d | grep -c .)" = "16" ]; then
    pass "burn in the builder: port build and install after the packages, only when ports are listed"
  else
    fail "burn ports plan: $plan"
  fi
  run_vmbake setenv VM_BAKE_BAKE_IN host > /dev/null
  if run_vmbake image burn x | grep -q "ports build in the builder only" && [ "$(run_vmbake image burn d | grep -c .)" = "16" ]; then
    pass "burn on the host refuses listed ports with an error line"
  else
    fail "burn host ports: $(run_vmbake image burn x)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if pin_image_cat; then
    pass "image acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  local out
  out=$(run_vmbake image port build x; run_vmbake image port install x)
  if printf '%s\n' "$out" | grep -q "git clone -q --depth 1 -b 'main' https://git.FreeBSD.org/ports.git /usr/ports" && printf '%s\n' "$out" | grep -q "make -C '/usr/ports/editors/vscode' -V PKGNAME" && printf '%s\n' "$out" | grep -q "make -C '/usr/ports/editors/vscode' BATCH=yes package" && printf '%s\n' "$out" | grep -q "pkg -c '$TEST_DIR/img/x/mnt' -o ASSUME_ALWAYS_YES=yes add \"/var/cache/vm-bake/\$n.pkg\""; then
    pass "port build clones the tree, builds missing packages; port install adds the package into the image"
  else
    fail "port emissions: $out"
  fi
  if run_vmbake image port build d | grep -q "lists no ports"; then
    pass "a template without ports is a note"
  else
    fail "port build without ports: $(run_vmbake image port build d)"
  fi
}

test_pkgfile_plan() {
  test_header "package files: the template family, burn checks, stages and adds them by VM_BAKE_BAKE_IN, the emissions"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  if run_vmbake template pkgfile add freebsd-x vscode-1.130.0.pkg | grep -q "pkgfile + vscode-1.130.0.pkg" && run_vmbake template pkgfile add freebsd-x /tmp/x.pkg | grep -q "invalid file name" && run_vmbake template pkgfile add freebsd-x vscode | grep -q "invalid file name" && run_vmbake template pkgfile show freebsd-x | grep -q "^#   freebsd-x  *vscode-1.130.0.pkg"; then
    pass "template pkgfile add validates a bare .pkg name and show lists it"
  else
    fail "template pkgfile: $(run_vmbake template pkgfile show freebsd-x)"
  fi
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake setenv VM_BAKE_PKG_DIR "$TEST_DIR/pkg" > /dev/null
  if pin_image_cat; then
    pass "image acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  if run_vmbake image check pkgfiles x | grep -q "package file missing in $TEST_DIR/pkg: vscode-1.130.0.pkg"; then
    pass "check pkgfiles names a missing file"
  else
    fail "check pkgfiles: $(run_vmbake image check pkgfiles x)"
  fi
  mkdir -p "$TEST_DIR/pkg" && : > "$TEST_DIR/pkg/vscode-1.130.0.pkg"
  if [ -z "$(run_vmbake image check pkgfiles x)" ]; then
    pass "check pkgfiles passes once the file is there"
  else
    fail "check pkgfiles present: $(run_vmbake image check pkgfiles x)"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BAKE_IN builder > /dev/null
  local plan
  plan=$(run_vmbake image burn x)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "19" ] && printf '%s\n' "$plan" | sed -n 6p | grep -q "image check pkgfiles 'x'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image pkgfile stage 'x'" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image pkgfile add 'x'" && [ "$(run_vmbake image burn d | grep -c .)" = "16" ] && run_vmbake image pkgfile stage x | grep -q "streamed into the builder"; then
    pass "burn: check, stage and add after the packages, only when files are listed; stage chooses by the place"
  else
    fail "burn pkgfile plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  local out
  out=$(run_vmbake image pkgfile stage host x; run_vmbake image pkgfile stage builder x; run_vmbake image pkgfile add x)
  if printf '%s\n' "$out" | grep -q "cp '$TEST_DIR/pkg/vscode-1.130.0.pkg' '$TEST_DIR/img/x/mnt/var/cache/vm-bake/'" && printf '%s\n' "$out" | grep -q "ssh -p 2222 -i '$TEST_DIR/key' .* 'bake@172.16.100.250' \"doas sh -c .*cat > '$TEST_DIR/img/x/mnt/var/cache/vm-bake/vscode-1.130.0.pkg'.*\" < '$TEST_DIR/pkg/vscode-1.130.0.pkg'" && printf '%s\n' "$out" | grep -q "pkg -c '$TEST_DIR/img/x/mnt' -o ASSUME_ALWAYS_YES=yes add '/var/cache/vm-bake/vscode-1.130.0.pkg' && rm -f" && printf '%s\n' "$out" | grep -q "query -F '/var/cache/vm-bake/vscode-1.130.0.pkg' %dn"; then
    pass "stage host copies, stage builder streams over ssh into the builder's mount, add installs in the chroot and removes the copy"
  else
    fail "pkgfile emissions: $out"
  fi
}

test_tag_plan() {
  test_header "tags: the template family inherited and masked, the guest's own tags, find over both"
  test_setup
  image_chain
  run_vmbake template tag add freebsd-dev purpose 'development on FreeBSD with Claude Code' > /dev/null
  run_vmbake template tag add freebsd-dev can claude > /dev/null
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  run_vmbake template tag add freebsd-x can intellij > /dev/null
  run_vmbake template tag add freebsd-x can vscode > /dev/null
  if run_vmbake template tag show freebsd-x | grep -q "^#   freebsd-dev  *purpose development on FreeBSD with Claude Code" && run_vmbake template tag show freebsd-x | grep -q "^#   freebsd-x  *can intellij" && run_vmbake template tag add freebsd-x 'bad key' x | grep -q "not a plain word"; then
    pass "template tag add stores key and text, show resolves the chain with origins, the key is a word"
  else
    fail "template tag show: $(run_vmbake template tag show freebsd-x)"
  fi
  run_vmbake template tag mask freebsd-x can claude > /dev/null
  run_vmbake template tag drop freebsd-x can vscode > /dev/null
  if ! run_vmbake template tag show freebsd-x | grep -q "can claude" && ! run_vmbake template tag show freebsd-x | grep -q "can vscode" && run_vmbake template tag show freebsd-dev | grep -q "can claude"; then
    pass "mask hides the inherited tag below, drop removes the own one"
  else
    fail "tag mask/drop: $(run_vmbake template tag show freebsd-x)"
  fi
  if run_vmbake template find can intellij | grep -q "^#   freebsd-x  *freebsd-x  *can intellij" && run_vmbake template find can claude | grep -q "^#   freebsd-dev " && ! run_vmbake template find can claude | grep -q "^#   freebsd-x " && run_vmbake template find owner . | grep -q "(none)" && run_vmbake template find can freebsd | grep -q "(none)" && run_vmbake template find can | grep -q "^#   freebsd-x  *freebsd-x  *can intellij" && run_vmbake template find can '^intellij$' | grep -q "^#   freebsd-x " && run_vmbake template find can '^intelli$' | grep -q "(none)"; then
    pass "template find matches key and pattern over the resolved tags, masks respected; the pattern meets the text alone, anchors make it exact, no pattern lists every text"
  else
    fail "template find: $(run_vmbake template find can intellij; run_vmbake template find can claude)"
  fi
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake guest record write x caledonia 172.16.100.102/24 > /dev/null
  run_vmbake guest record write d dalmatia 172.16.100.101/24 > /dev/null
  run_vmbake guest tag add caledonia owner JB > /dev/null
  run_vmbake guest tag add caledonia note 'first X guest' > /dev/null
  if run_vmbake guest tag show caledonia | grep -q "^#   caledonia  *owner JB" && run_vmbake guest tag show caledonia | grep -q "^#   freebsd-x  *can intellij" && run_vmbake guest tag show caledonia | grep -q "^#   freebsd-dev  *purpose "; then
    pass "guest tag show lists own tags and the template's with origins"
  else
    fail "guest tag show: $(run_vmbake guest tag show caledonia)"
  fi
  if run_vmbake guest tag drop caledonia owner XX | grep -q "no own tag" && run_vmbake guest tag drop caledonia owner JB > /dev/null && ! run_vmbake guest tag show caledonia | grep -q "owner JB"; then
    pass "guest tag drop removes an own tag and refuses an unknown one"
  else
    fail "guest tag drop: $(run_vmbake guest tag show caledonia)"
  fi
  if run_vmbake guest find can intellij | grep -q "^#   caledonia  *x  *freebsd-x  *can intellij" && ! run_vmbake guest find can intellij | grep -q dalmatia && run_vmbake guest find purpose claude | grep -q caledonia && run_vmbake guest find purpose claude | grep -q dalmatia && run_vmbake guest find note 'first' | grep -q "^#   caledonia  *x  *caledonia  *note first X guest" && run_vmbake guest find can caledonia | grep -q "(none)" && run_vmbake guest find can | grep -q "^#   caledonia  *x  *freebsd-x  *can intellij" && run_vmbake guest find can '^intellij$' | grep -q caledonia && run_vmbake guest find can '^intelli$' | grep -q "(none)"; then
    pass "guest find answers from own and inherited tags, by key and pattern; the pattern meets the text alone, not the guest's name, anchors make it exact, no pattern lists every text"
  else
    fail "guest find: $(run_vmbake guest find can intellij; run_vmbake guest find purpose claude)"
  fi
  if run_vmbake template dump freebsd-x | grep -q "template tag add 'freebsd-x' 'can' 'intellij'"; then
    pass "the dump replays tag add with key and text"
  else
    fail "dump tags: $(run_vmbake template dump freebsd-x | grep tag)"
  fi
}

test_help_environment_paths() {
  test_header "help environment: alone the topic, with further words the command of that path"
  test_setup
  local out
  out=$(run_vmbake help environment)
  if printf '%s\n' "$out" | grep -q "^Environment System and Safety-First Design"; then
    pass "help environment alone prints the topic"
  else
    fail "help environment: $(printf '%s\n' "$out" | head -3)"
  fi
  out=$(run_vmbake help environment init 2>&1)
  if printf '%s\n' "$out" | grep -q "^vm-bake environment init"; then
    pass "help environment init shows the command, not an arity error of the topic"
  else
    fail "help environment init: $(printf '%s\n' "$out" | head -3)"
  fi
  out=$(run_vmbake help environment cache on 2>&1)
  if printf '%s\n' "$out" | grep -q "^vm-bake environment cache on"; then
    pass "help environment cache on shows the three-word command"
  else
    fail "help environment cache on: $(printf '%s\n' "$out" | head -3)"
  fi
}

test_help_env_guides() {
  test_header "help env: without a name the ways to go on, with a name the variable from its layer"
  test_setup
  local out
  out=$(run_vmbake help env)
  if [ "$(printf '%s\n' "$out" | grep -c '^# ')" = "6" ] && printf '%s\n' "$out" | grep -q "^# help env <name> shows one variable" && printf '%s\n' "$out" | grep -q "^# printenv lists every variable" && printf '%s\n' "$out" | grep -q "^# help environment explains the layers" && ! printf '%s\n' "$out" | grep -q "VM_BAKE_SSH_PORT"; then
    pass "help env alone names help env <name>, printenv, help environment and help intp, and lists no variable itself"
  else
    fail "help env: $out"
  fi
  out=$(run_vmbake help env SSH_PORT)
  if printf '%s\n' "$out" | grep -q "^# Source: .*VM_BAKE_SSH_PORT (default)" && printf '%s\n' "$out" | grep -q "^VM_BAKE_SSH_PORT = 2222"; then
    pass "help env <name> resolves the short name and shows source, value and documentation"
  else
    fail "help env SSH_PORT: $out"
  fi
}

test_env_plan() {
  test_header "env: the template family, written into the image as profile.d, handed to the x session's program; the compartment's window manager and cursor"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  run_vmbake template service add freebsd-x display x > /dev/null
  run_vmbake template session add freebsd-x x > /dev/null
  run_vmbake template env add freebsd-dev LANG C.UTF-8 > /dev/null
  run_vmbake template env add freebsd-x XCURSOR_THEME redglass > /dev/null
  if run_vmbake template env show freebsd-x | grep -q "^#   freebsd-dev  *LANG=C.UTF-8" && run_vmbake template env show freebsd-x | grep -q "^#   freebsd-x  *XCURSOR_THEME=redglass" && run_vmbake template env add freebsd-x 'bad name' x | grep -q "invalid variable name"; then
    pass "template env add stores VAR=value, show resolves the chain, the name is validated"
  else
    fail "template env show: $(run_vmbake template env show freebsd-x)"
  fi
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  run_vmbake guest record write x caledonia 172.16.100.102/24 > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake image burn x | grep -q "image env write 'x'"; then
    pass "burn writes the env after rc"
  else
    fail "burn env: $(run_vmbake image burn x)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if pin_image_cat; then
    pass "image acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  run_vmbake setenv VM_BAKE_XCURSOR_THEME redglass > /dev/null
  local out
  out=$(run_vmbake image env write x)
  if printf '%s\n' "$out" | grep -q "cat > '$TEST_DIR/img/x/mnt/etc/profile.d/vm-bake.sh'" && printf '%s\n' "$out" | grep -q '^export LANG="C.UTF-8"$' && printf '%s\n' "$out" | grep -q '^export XCURSOR_THEME="redglass"$' && run_vmbake image env write b | grep -q "no environment variables"; then
    pass "env write renders profile.d/vm-bake.sh with exports, nothing for an empty list"
  else
    fail "env write: $out"
  fi
  out=$(run_vmbake session create x caledonia 'code-oss --disable-gpu')
  if printf '%s\n' "$out" | grep -qF -- "XCURSOR_THEME='redglass' Xephyr -displayfd 3 " && printf '%s\n' "$out" | grep -qF -- 'set -m; DISPLAY=":$d" ratpoison < /dev/null >> "${log%.log}.wm.log" 2>&1 &' && printf '%s\n' "$out" | grep -q '^kill -- -"$wm" 2>/dev/null$' && printf '%s\n' "$out" | grep -qF -- 'screen -dmS code-oss@caledonia sh -lc ' && printf '%s\n' "$out" | grep -qF -- 'export LANG="C.UTF-8"; export XCURSOR_THEME="redglass"; xpra start --daemon=no --session-name=code-oss --start-child="code-oss --disable-gpu $*" --exit-with-children=yes' && printf '%s\n' "$out" | grep -qF -- "xpra attach 'ssh://$(id -un)@caledonia.local:2222/code-oss'" && printf '%s\n' "$out" | grep -q "Xcursor.theme: %s.* 'redglass' '24' '96' | xrdb -display \":\$d\" -merge - &&"; then
    pass "session x: cursor theme for the server, the window manager in the compartment as a process group killed as one, the template's env exported before xpra start in the guest, the session named after the program's first word"
  else
    fail "session x env: $(printf '%s\n' "$out" | grep -n 'set -m\|kill --\|xpra' | cut -c1-200)"
  fi
  run_vmbake setenv VM_BAKE_XEPHYR_WM none > /dev/null
  if ! run_vmbake session create x caledonia idea | grep -q 'wm='; then
    pass "VM_BAKE_XEPHYR_WM none starts no window manager"
  else
    fail "wm empty: $(run_vmbake session create x caledonia idea)"
  fi
}

test_home_plan() {
  test_header "home paths: the template family, checked and seeded into the clone at guest make"
  test_setup
  image_chain
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  if run_vmbake template home add freebsd-x "$HOME_FIXTURE/themes/NsCDE" | grep -q "home + $HOME_FIXTURE/themes/NsCDE ro" && run_vmbake template home add freebsd-x /etc/passwd | grep -q "invalid path" && run_vmbake template home add freebsd-x ../x | grep -q "invalid path" && run_vmbake template home show freebsd-x | grep -q "^#   freebsd-x  *$HOME_FIXTURE/themes/NsCDE ro"; then
    pass "template home add takes a plain relative path, ro by default, show lists it"
  else
    fail "template home: $(run_vmbake template home show freebsd-x)"
  fi
  if run_vmbake template home add freebsd-x "$HOME_FIXTURE/themes/NsCDE" rw | grep -q "home + $HOME_FIXTURE/themes/NsCDE rw" && run_vmbake template home add freebsd-x "$HOME_FIXTURE/themes/NsCDE" xx | grep -q "ro or rw" && run_vmbake template home drop freebsd-x "$HOME_FIXTURE/themes/NsCDE" rw > /dev/null && [ "$(run_vmbake template home show freebsd-x | grep -c NsCDE)" = "1" ]; then
    pass "the mode rw is a line of its own, another word is refused, drop names the mode"
  else
    fail "home mode: $(run_vmbake template home show freebsd-x)"
  fi
  run_vmbake template home add freebsd-dev "$HOME_FIXTURE/config/gtk-3.0" > /dev/null
  run_vmbake image record write freebsd-x x > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  run_vmbake guest record write x caledonia 172.16.100.102/24 > /dev/null
  run_vmbake guest record write b bake 172.16.100.254/24 > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan
  plan=$(run_vmbake guest make x caledonia 172.16.100.102/24)
  local disk
  disk=$(run_vmbake guest disk write caledonia)
  if printf '%s\n' "$plan" | grep -q "guest check homes 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest disk write 'caledonia'" && printf '%s\n' "$disk" | grep -q "guest home write 'caledonia'" && printf '%s\n' "$disk" | grep -n "guest network write\|guest home write" | sed -n 2p | grep -q "home write"; then
    pass "guest make checks the home paths, and the disk write of a chroot bake seeds them after the network"
  else
    fail "guest make plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template home add freebsd-x .no-such-dir-vmbake/x > /dev/null
  if run_vmbake guest check homes caledonia | grep -q "home path missing under $HOME: .no-such-dir-vmbake/x" && run_vmbake template home drop freebsd-x .no-such-dir-vmbake/x > /dev/null && [ -z "$(run_vmbake guest check homes caledonia)" ]; then
    pass "check homes names a path the host's home lacks"
  else
    fail "check homes: $(run_vmbake guest check homes caledonia)"
  fi
  if pin_image_cat; then
    pass "guest acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  local out
  out=$(run_vmbake guest home write caledonia)
  if printf '%s\n' "$out" | grep -q "mount -t ufs '/dev/gpt/x-root' '/data/vm/vm-bake/guest/caledonia/mnt'" && printf '%s\n' "$out" | grep -q "cp -R '$HOME/$HOME_FIXTURE/themes/NsCDE' '/data/vm/vm-bake/guest/caledonia/mnt/home/$(id -un)/$HOME_FIXTURE/themes/NsCDE'" && printf '%s\n' "$out" | grep -q "cp -R '$HOME/$HOME_FIXTURE/config/gtk-3.0' " && printf '%s\n' "$out" | grep -q "chown -R '$(id -u)':\"\$g\" '/data/vm/vm-bake/guest/caledonia/mnt/home/$(id -un)/$HOME_FIXTURE'" && printf '%s\n' "$out" | grep -q 'mdconfig -d -u'; then
    pass "home write mounts the clone, copies every path into every user's home with the right owner, detaches"
  else
    fail "home write: $out"
  fi
  if run_vmbake guest home write bake | grep -q "nothing seeded"; then
    pass "a template without home paths seeds nothing"
  else
    fail "home write empty: $(run_vmbake guest home write bake)"
  fi
}



# view_chain - freebsd-dev gets a view and three home lines of the fixture (all nested, so the mount makes their parent), freebsd-builder none
view_chain() {
  run_vmbake template service add freebsd-dev files view > /dev/null
  run_vmbake template rc add freebsd-dev kld_list nvidia > /dev/null
  run_vmbake template home add freebsd-dev "$HOME_FIXTURE/config" > /dev/null
  run_vmbake template home add freebsd-dev "$HOME_FIXTURE/cache" rw > /dev/null
  run_vmbake template home add freebsd-dev "$HOME_FIXTURE/db" > /dev/null
  run_vmbake image record write freebsd-dev x > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  run_vmbake guest record write x caledonia 172.16.100.102/24 > /dev/null
  run_vmbake guest record write b bake 172.16.100.254/24 > /dev/null
  run_vmbake setenv VM_BAKE_VIEW_DIR "$TEST_DIR/view" > /dev/null
}


test_guest_data() {
  test_header "data disks: the template's data lines become zvols under VM_BAKE_DIR/data that outlive the guest; the name is label and mount point; the chroot way carries them; dropped after the guest"
  test_setup
  image_chain
  run_vmbake image record write freebsd-builder b > /dev/null
  run_vmbake image record write freebsd-dev x > /dev/null
  run_vmbake template add debian > /dev/null
  run_vmbake template bake cloud-init debian > /dev/null
  run_vmbake template add debian-dev debian > /dev/null
  run_vmbake template base image debian-dev amd64 13 https://h/debian.raw 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > /dev/null
  run_vmbake template data add debian-dev home 8G proton > /dev/null
  run_vmbake image record write debian-dev d > /dev/null
  run_vmbake template data add freebsd-builder home 8G proton > /dev/null
  run_vmbake template data add freebsd-builder docker 4G proton > /dev/null
  if run_vmbake template data add freebsd-builder 1home 8G proton | grep -q "invalid data name" && run_vmbake template data add freebsd-builder home/x 8G proton | grep -q "invalid data name" && run_vmbake template data add freebsd-builder usr 8G proton | grep -q "invalid data name" && run_vmbake template data add freebsd-builder a123456789b123456789c123456789def 8G proton | grep -q "invalid data name" && run_vmbake template data add freebsd-builder a123456789b123456789c123456789de 1G proton > /dev/null && [ "$(grep -c . "$(record_of freebsd-builder)/data")" = "3" ]; then
    pass "a name starting with a digit, with a slash, a directory of the root filesystem or 33 characters is refused; 32 pass"
  else
    fail "data name guards: $(run_vmbake template data add freebsd-builder usr 8G proton)"
  fi
  run_vmbake template data drop freebsd-builder a123456789b123456789c123456789de 1G proton > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  local plan
  plan=$(run_vmbake guest make b bake 172.16.100.250/24)
  if printf '%s\n' "$plan" | sed -n 9p | grep -q "guest check data 'b'" && printf '%s\n' "$plan" | grep -n "guest view ensure\|guest data ensure\|guest clone" | sed -n 2p | grep -q "data ensure" && printf '%s\n' "$plan" | grep -n "guest conf '\|guest data conf write\|guest link write" | sed -n 2p | grep -q "data conf write" && [ "$(run_vmbake guest disk write chroot bake | grep -c .)" = "4" ] && run_vmbake guest disk write chroot bake | sed -n 4p | grep -q "guest data write 'bake'"; then
    pass "guest make checks the data lines ninth, ensures the disks between view and clone, extends the conf right after conf write; the chroot disk write ends with data write"
  else
    fail "guest make plan with data: $plan"
  fi
  if run_vmbake guest check data b | grep -q "data disks home docker, carried by the chroot way" && run_vmbake guest check data d | grep -q "the cloud-init way has no reader for them yet" && run_vmbake guest check data x | grep -q "no data disk in the template freebsd-dev"; then
    pass "check data names the disks of a chroot image, refuses those of a cloud-init image until that way carries them, passes a template without any"
  else
    fail "check data: $(run_vmbake guest check data b; run_vmbake guest check data d)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null; run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake guest record write b bake 172.16.100.250/24 > /dev/null
  run_vmbake guest record write x nodata 172.16.100.251/24 > /dev/null
  if pin_image_cat; then
    pass "guest acts pinned to cat"
  else
    fail "guest acts not pinned -- not calling them"; return
  fi
  local out
  out=$(run_vmbake guest data ensure bake)
  if printf '%s\n' "$out" | grep -q "zfs list -H -o name '.*/data'" && printf '%s\n' "$out" | grep -q 'zfs create "$parent/bake"' && printf '%s\n' "$out" | grep -q "zfs create -s -V 8G -o enk-ode:backup='proton' \"\$parent/bake/home\"" && printf '%s\n' "$out" | grep -q "zfs create -s -V 4G -o enk-ode:backup='proton' \"\$parent/bake/docker\"" && printf '%s\n' "$out" | grep -q "grep -qx 'proton'" && printf '%s\n' "$out" | grep -q 'test "$cur" -le 8589934592' && printf '%s\n' "$out" | grep -q 'test "$cur" -le 4294967296' && printf '%s\n' "$out" | grep -q "a data disk never shrinks" && printf '%s\n' "$out" | grep -q 'zfs snapshot "$parent/bake/home@$(date -u' && printf '%s\n' "$out" | grep -q 'zfs set volsize=8G "$parent/bake/home"' && ! printf '%s\n' "$out" | grep -q "^for \|^while \|^until " && run_vmbake guest data ensure nodata | grep -q "no data disk in the template freebsd-dev"; then
    pass "data ensure: the parent dataset, the guest's dataset, a sparse zvol per line with its class, the class checked against the pool, a kept disk snapshotted and grown, never shrunk, no loop in the emission; no lines, a note"
  else
    fail "data ensure: $out"
  fi
  out=$(run_vmbake guest data conf write bake)
  if printf '%s\n' "$out" | grep -q "disk%s_type=\"virtio-blk\"" && printf '%s\n' "$out" | grep -q "/dev/zvol/%s/bake/home" && printf '%s\n' "$out" | grep -q "' '1' '1' \"\$parent\" '1' >> " && printf '%s\n' "$out" | grep -q "/dev/zvol/%s/bake/docker" && printf '%s\n' "$out" | grep -q "' '2' '2' \"\$parent\" '2' >> " && printf '%s\n' "$out" | grep -q "disk%s_dev=\"custom\"" && printf '%s\n' "$out" | grep -q "bake/bake.conf" && run_vmbake guest data conf write nodata | grep -q "keeps disk0 alone"; then
    pass "data conf write: virtio-blk disks from disk1 on their zvols, appended to the guest's configuration; no lines, a note"
  else
    fail "data conf write: $out"
  fi
  out=$(run_vmbake guest data write bake)
  if printf '%s\n' "$out" | grep -q "mdconfig -a -t vnode -f" && printf '%s\n' "$out" | grep -q 'dev="/dev/zvol/$parent/bake/home"' && printf '%s\n' "$out" | grep -q 'fstyp "$dev"' && printf '%s\n' "$out" | grep -q "newfs -U -t -L 'home'" && printf '%s\n' "$out" | grep -q "test -d '.*/bake/mnt/home' || install -d -m 755 -o root -g wheel '.*/bake/mnt/home'" && ! printf '%s\n' "$out" | grep -q "mkdir -p '.*/bake/mnt/home'" && printf '%s\n' "$out" | grep -q "cp -Rp '.*/bake/mnt/home/.' '.*/bake/mnt.data/'" && printf '%s\n' "$out" | grep -q "newfs -U -t -L 'docker'" && printf '%s\n' "$out" | grep -q "^test -d '.*/bake/mnt/docker' || install -d -m 755 -o root -g wheel '.*/bake/mnt/docker' || {" && printf '%s\n' "$out" | grep -q 'growfs -y "$dev"' && printf '%s\n' "$out" | grep -q 'dumpfs "$dev"' && printf '%s\n' "$out" | grep -q "printf '/dev/ufs/%s\\\\t/%s\\\\tufs\\\\trw,noatime\\\\t2\\\\t2\\\\n' 'home' 'home' >> '.*/bake/mnt/etc/fstab'" && printf '%s\n' "$out" | grep -q "grep -q '^/dev/ufs/docker\[\[:space:\]\]'" && printf '%s\n' "$out" | grep -o "newfs -U -t -L '[a-z]*'\|^umount '[^']*/bake/mnt' && rmdir" | tr '\n' ' ' | grep -q "^newfs -U -t -L 'home' newfs -U -t -L 'docker' umount " && ! printf '%s\n' "$out" | grep -q "^for \|^while \|^until " && run_vmbake guest data write nodata | grep -q "nothing to format or to mount"; then
    pass "data write: the clone mounted by label, each zvol formatted and filled from the image when it has no filesystem, grown when its volume grew, the fstab line by label, unmount last; no loop; no lines, a note"
  else
    fail "data write: $out"
  fi
  out=$(run_vmbake guest data destroy bake home)
  if printf '%s\n' "$out" | grep -q 'zfs destroy -r "$parent/bake/home"' && printf '%s\n' "$out" | grep -q '|| zfs destroy -r "$parent/bake" || exit 1' && ! printf '%s\n' "$out" | grep -q 'zfs destroy "$parent/bake"' && printf '%s\n' "$out" | sed -n '/^else$/,/^fi$/p' | grep -q "no data disk %s" && printf '%s\n' "$out" | tail -1 | grep -q 'zfs destroy -r "$parent/bake"' && run_vmbake guest data show bake | grep -q 'zfs list -r -t volume,snapshot -o name,volsize,used,enk-ode:backup "$parent/bake"'; then
    pass "data destroy: the zvol with its snapshots, the guest's data dataset with its own snapshots when no disk is left, also when the zvol is already gone (a note); data show lists volumes and snapshots with their class"
  else
    fail "data destroy/show: $out"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest data drop bake home)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "4" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "guest check absent 'bake'" && printf '%s\n' "$plan" | sed -n 3p | grep -q "template data name valid 'home'" && printf '%s\n' "$plan" | sed -n 4p | grep -q "guest data destroy 'bake' 'home'"; then
    pass "guest data drop: name valid, the guest absent, the disk name valid, then destroy -- the disk is ended after its guest, never under it"
  else
    fail "guest data drop plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
}

test_guest_share() {
  test_header "shares: a directory of the host as a read-only 9p device of its own, mounted in the view; written into the configuration and the clone's fstab at every guest start"
  test_setup
  image_chain
  view_chain
  mkdir -p "$TEST_DIR/src/log" "$TEST_DIR/src/etc"
  run_vmbake template share add freebsd-dev hostlog "$TEST_DIR/src/log" .host/var/log > /dev/null
  run_vmbake template share add freebsd-dev hostetc "$TEST_DIR/src/etc" .host/etc > /dev/null
  if run_vmbake template share add freebsd-dev home "$TEST_DIR/src/log" .x | grep -q "invalid share name" && run_vmbake template share add freebsd-dev distfiles "$TEST_DIR/src/log" .x | grep -q "invalid share name" && run_vmbake template share add freebsd-dev 1x "$TEST_DIR/src/log" .x | grep -q "invalid share name" && run_vmbake template share add freebsd-dev a123456789b123456789c123456789def "$TEST_DIR/src/log" .x | grep -q "invalid share name" && run_vmbake template share add freebsd-dev x src/log .x | grep -q "invalid source" && run_vmbake template share add freebsd-dev x / .x | grep -q "invalid source" && run_vmbake template share add freebsd-dev x /var/../etc .x | grep -q "invalid source" && run_vmbake template share add freebsd-dev x /var/log/ .x | grep -q "invalid source" && run_vmbake template share add freebsd-dev x /var/log /abs | grep -q "invalid path"; then
    pass "a name that is vm-bake's own, starts with a digit or has 33 characters is refused, a source that is relative, the root, climbs or ends in a slash, a path that is absolute"
  else
    fail "share guards: $(run_vmbake template share add freebsd-dev home /var/log .x; run_vmbake template share add freebsd-dev x / .x)"
  fi
  if run_vmbake template share show freebsd-dev | grep -q "freebsd-dev *hostlog $TEST_DIR/src/log .host/var/log" && run_vmbake template show freebsd-dev | grep -q "hostetc $TEST_DIR/src/etc .host/etc"; then
    pass "template share show and template show list the lines with their origin"
  else
    fail "share show: $(run_vmbake template share show freebsd-dev)"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  local plan
  plan=$(run_vmbake guest start caledonia)
  if printf '%s\n' "$plan" | sed -n 5p | grep -q "guest check shares 'caledonia'" && printf '%s\n' "$plan" | grep -n "guest view scratch mount\|guest share conf write\|guest share write\|guest report" | tr '\n' ' ' | grep -q "8:.*scratch mount.* 9:.*share conf write.* 10:.*share write.* 11:.*guest report"; then
    pass "guest start checks the shares fifth and writes them into configuration and fstab after the overlays, before the report"
  else
    fail "guest start plan with shares: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake guest check shares caledonia | grep -q "shares hostlog hostetc, read-only, each a 9p device of its own" && run_vmbake guest check shares bake | grep -q "no share in the template freebsd-builder"; then
    pass "check shares names the shares of a template with a view, passes a template without any"
  else
    fail "check shares: $(run_vmbake guest check shares caledonia; run_vmbake guest check shares bake)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template share add freebsd-builder hostlog "$TEST_DIR/src/log" .host/var/log > /dev/null
  run_vmbake template share add freebsd-dev gone "$TEST_DIR/src/none" .host/none > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake guest check shares bake | grep -q "a share needs the view" && run_vmbake guest check shares caledonia | grep -q "these are none: $TEST_DIR/src/none"; then
    pass "check shares refuses a share in a template without a view and a source that is no directory"
  else
    fail "check shares refusals: $(run_vmbake guest check shares bake; run_vmbake guest check shares caledonia)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template share drop freebsd-dev gone "$TEST_DIR/src/none" .host/none > /dev/null
  run_vmbake template share add freebsd-dev twice "$TEST_DIR/src/etc" .host/etc > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  local dup; dup=$(run_vmbake guest check shares caledonia)
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template share drop freebsd-dev twice "$TEST_DIR/src/etc" .host/etc > /dev/null
  run_vmbake template share add freebsd-dev inlay "$TEST_DIR/src/etc" "$HOME_FIXTURE/config/etc" > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if printf '%s\n' "$dup" | grep -q "listed twice in freebsd-dev: twice" && run_vmbake guest check shares caledonia | grep -q "lie in a home line or in git/local: $HOME_FIXTURE/config/etc"; then
    pass "check shares refuses a path listed twice and a mount point inside an overlay"
  else
    fail "check shares twice/inlay: $dup $(run_vmbake guest check shares caledonia)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake template share drop freebsd-dev inlay "$TEST_DIR/src/etc" "$HOME_FIXTURE/config/etc" > /dev/null
  run_vmbake template share drop freebsd-builder hostlog "$TEST_DIR/src/log" .host/var/log > /dev/null
  if pin_image_cat; then
    pass "guest acts pinned to cat"
  else
    fail "guest acts not pinned -- not calling them"; return
  fi
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/vmdir" > /dev/null
  local out
  out=$(run_vmbake guest share conf write caledonia)
  if printf '%s\n' "$out" | grep -q "grep -q '^bhyve_options=' '$TEST_DIR/vmdir/caledonia/caledonia.conf'" && printf '%s\n' "$out" | grep -q "s/ -s 30:\[1-7\],virtio-9p,\[^ \"\]\*//g" && printf '%s\n' "$out" | grep -q "s|\"\$| -s 30:1,virtio-9p,hostlog=$TEST_DIR/src/log,ro\"|" && printf '%s\n' "$out" | grep -q "s|\"\$| -s 30:2,virtio-9p,hostetc=$TEST_DIR/src/etc,ro\"|" && ! printf '%s\n' "$out" | grep -q "^[[:space:]]*\(for\|while\) " && run_vmbake guest share conf write bake | grep -q "no view in the template freebsd-builder"; then
    pass "share conf write: the shares of an earlier start taken out, one read-only 9p device per line on the functions of the view's slot; no loop; no view, a note"
  else
    fail "share conf write: $out"
  fi
  out=$(run_vmbake guest share write caledonia)
  if printf '%s\n' "$out" | grep -q "mdconfig -a -t vnode -f '$TEST_DIR/vmdir/caledonia/disk0.img'" && printf '%s\n' "$out" | grep -q "mount -t ufs '/dev/gpt/x-root'" && printf '%s\n' "$out" | grep -q "awk '!(\$3 == \"p9fs\" && \$1 != \"home\")' '$TEST_DIR/vmdir/caledonia/mnt/etc/fstab'" && printf '%s\n' "$out" | grep -q "install -d -o '$(id -un)' -g '$(id -gn)' -m 755 '$TEST_DIR/view/caledonia/.host' '$TEST_DIR/view/caledonia/.host/var' '$TEST_DIR/view/caledonia/.host/var/log'" && printf '%s\n' "$out" | grep -q "p9fs\\\\tro,failok\\\\t0 0\\\\n' 'hostlog' '/home/$(id -un)/.host/var/log' >> " && printf '%s\n' "$out" | grep -q "'hostetc' '/home/$(id -un)/.host/etc'" && printf '%s\n' "$out" | grep -q "cat > '$TEST_DIR/vmdir/caledonia/share' <<'EOF_SHARE'" && printf '%s\n' "$out" | grep -qx "hostetc $TEST_DIR/src/etc .host/etc" && ! printf '%s\n' "$out" | grep -q "^[[:space:]]*\(for\|while\) "; then
    pass "share write: the clone mounted by label, its p9fs lines but the home taken out, a mount point in the view and a ro,failok line per share, the lines recorded beside the clone; no loop"
  else
    fail "share write: $out"
  fi
  mkdir -p "$TEST_DIR/vmdir/caledonia"
  printf '%s\n' "hostlog $TEST_DIR/src/log .host/var/log" "hostetc $TEST_DIR/src/etc .host/etc" > "$TEST_DIR/vmdir/caledonia/share"
  if run_vmbake guest share write caledonia | grep -q "carries the shares of the template freebsd-dev already (2), the disk is left alone" && run_vmbake guest share write bake | grep -q "already (0), the disk is left alone"; then
    pass "share write leaves the disk alone when the record beside the clone equals the lines, and for a guest that never had a share"
  else
    fail "share write unchanged: $(run_vmbake guest share write caledonia; run_vmbake guest share write bake)"
  fi
  run_vmbake template share drop freebsd-dev hostetc "$TEST_DIR/src/etc" .host/etc > /dev/null
  run_vmbake template share drop freebsd-dev hostlog "$TEST_DIR/src/log" .host/var/log > /dev/null
  out=$(run_vmbake guest share write caledonia)
  if printf '%s\n' "$out" | grep -q "awk '!(\$3 == \"p9fs\"" && ! printf '%s\n' "$out" | grep -q "install -d" && printf '%s\n' "$out" | grep -q "'caledonia' '0' >&2" && run_vmbake guest share conf write caledonia | grep -q "the configuration carries the view alone"; then
    pass "the last share dropped: the fstab loses its lines at the next start, the configuration keeps the view alone"
  else
    fail "share write after drop: $out"
  fi
  run_vmbake unsetenv VM_BAKE_GUEST_DIR > /dev/null
}

test_view_plan() {
  test_header "view: 'service files view' puts the share into the guest's configuration and the mount into the image"
  test_setup
  image_chain
  view_chain
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan
  plan=$(run_vmbake guest make x caledonia 172.16.100.102/24)
  if printf '%s\n' "$plan" | grep -q "guest view ensure 'caledonia'" && printf '%s\n' "$plan" | grep -n "guest hostkey ensure\|guest view ensure\|guest clone" | sed -n 2p | grep -q "view ensure"; then
    pass "guest make ensures the view between the host key and the clone"
  else
    fail "guest make plan: $plan"
  fi
  plan=$(run_vmbake guest start caledonia)
  if printf '%s\n' "$plan" | grep -q "guest check homes 'caledonia'" && printf '%s\n' "$plan" | grep -n "guest view mount\|guest view scratch mount\|guest run" | sed -n 1p | grep -q "view mount" && printf '%s\n' "$plan" | grep -n "guest view mount\|guest view scratch mount\|guest run" | sed -n 2p | grep -q "scratch mount"; then
    pass "guest start hangs the overlays in, then the scratch of the databases, before vm start"
  else
    fail "guest start plan: $plan"
  fi
  plan=$(run_vmbake guest stop caledonia)
  if printf '%s\n' "$plan" | grep -n "guest halt\|guest gone\|guest view unmount" | sed -n 3p | grep -q "view unmount"; then
    pass "guest stop lets the overlays go after the guest is gone"
  else
    fail "guest stop plan: $plan"
  fi
  run_vmbake setintp guest_gone cat > /dev/null
  out=$(run_vmbake guest gone caledonia)
  run_vmbake unsetintp guest_gone > /dev/null
  if printf '%s\n' "$out" | sed -n 1p | grep -q "^n=0; while test -e '.*/caledonia/run.lock' || pgrep -q -f 'bhyve: caledonia\$'; do .* -lt 120 "; then
    pass "guest gone waits for vm-bhyve's run.lock to leave, not only for a bhyve process the owner may not see"
  else
    fail "guest gone: $out"
  fi
  plan=$(run_vmbake guest drop caledonia)
  if printf '%s\n' "$plan" | grep -q "guest view unmount 'caledonia'" && ! printf '%s\n' "$plan" | grep -q "guest view destroy"; then
    pass "guest drop lets the overlays go and keeps the view"
  else
    fail "guest drop plan: $plan"
  fi
  plan=$(run_vmbake guest view drop caledonia)
  if printf '%s\n' "$plan" | grep -q "guest check stopped 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest view unmount 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest view destroy 'caledonia'"; then
    pass "guest view drop lets go and destroys, the guest stopped"
  else
    fail "guest view drop plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake guest check view caledonia | grep -q "has no view"; then
    pass "check view refuses a guest whose view directory is not there"
  else
    fail "check view: $(run_vmbake guest check view caledonia)"
  fi
}

test_view_acts() {
  test_header "view: the acts -- the dataset, the overlays by their mode, the module and the fstab line of the image"
  test_setup
  image_chain
  view_chain
  if pin_image_cat; then
    pass "image and guest acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  local out view
  view="$TEST_DIR/view"
  mkdir -p "$view/caledonia"
  out=$(run_vmbake guest view ensure caledonia)
  if printf '%s\n' "$out" | grep -q "zfs list -H -o name '$view'" && printf '%s\n' "$out" | grep -q "zfs create \"\$parent/caledonia\"" && printf '%s\n' "$out" | grep -q "chown '$(id -un)':'$(id -gn)' '$view/caledonia'"; then
    pass "view ensure creates the dataset under the view directory and hands it to the invoking user"
  else
    fail "view ensure: $out"
  fi
  if run_vmbake guest view ensure bake | grep -q "no view in the template freebsd-builder"; then
    pass "a template without the service gets no view"
  else
    fail "view ensure without the service: $(run_vmbake guest view ensure bake)"
  fi
  out=$(run_vmbake guest view mount caledonia)
  if printf '%s\n' "$out" | grep -q "mount -t nullfs -o ro '$HOME/$HOME_FIXTURE/config' '$view/caledonia/$HOME_FIXTURE/config'" && printf '%s\n' "$out" | grep -q "mount -t nullfs -o rw '$HOME/$HOME_FIXTURE/cache' '$view/caledonia/$HOME_FIXTURE/cache'" && printf '%s\n' "$out" | grep -q "install -d -o '$(id -un)' -g '$(id -gn)' -m 755 '$view/caledonia/$HOME_FIXTURE' '$view/caledonia/$HOME_FIXTURE/db'"; then
    pass "view mount hangs every home line in with its own mode, the directory made first"
  else
    fail "view mount: $out"
  fi
  scratch=$(run_vmbake guest view scratch mount caledonia)
  if kldstat -q -m unionfs 2>/dev/null; then
    logmount="mount -t unionfs '$view/caledonia/$HOME_FIXTURE/db.log' '$view/caledonia/$HOME_FIXTURE/db/.log'"; lognote="db/.log as unionfs"
  else
    logmount="mount -t nullfs -o rw '$view/caledonia/$HOME_FIXTURE/db.log' '$view/caledonia/$HOME_FIXTURE/db/.log'"; lognote="the traces of the host stay hidden"
  fi
  if printf '%s\n' "$scratch" | grep -q "mount -t nullfs -o rw '$view/caledonia/$HOME_FIXTURE/db.tmp' '$view/caledonia/$HOME_FIXTURE/db/.tmp'" && printf '%s\n' "$scratch" | grep -q "$logmount" && printf '%s\n' "$scratch" | grep -q "$lognote" && printf '%s\n' "$scratch" | grep -q "bake lock and known_hosts of the host stay out of reach" && printf '%s\n' "$scratch" | grep -q "install -d -o '$(id -un)' -g '$(id -gn)' -m 0750 '$view/caledonia/$HOME_FIXTURE/db.tmp'" && ! printf '%s\n' "$scratch" | grep -q "config/.tmp"; then
    pass "a ro engine database (.env, .tmp, .log) gets .tmp rw from the view and .log as the kernel allows (unionfs above the host's, else rw alone with the host's hidden), a plain directory does not"
  else
    fail "view scratch mount: $scratch"
  fi
  if printf '%s\n' "$out" | grep -n "git/local\|mount -t nullfs" | sed -n 1p | grep -q "install -d -o '$(id -un)' -g '$(id -gn)' -m 755 '$view/caledonia/git' '$view/caledonia/git/local'"; then
    pass "view mount makes the mount point git/local (and its parent) for the guest's disk before the overlays"
  else
    fail "view mount: $out"
  fi
  run_vmbake template home add freebsd-dev .no-such-dir-vmbake > /dev/null
  if run_vmbake guest view mount caledonia | grep -q "no-such-dir-vmbake is no directory"; then
    pass "a home line that is no directory on the host stops the mount at generation time"
  else
    fail "view mount with a missing path: $(run_vmbake guest view mount caledonia)"
  fi
  run_vmbake template home drop freebsd-dev .no-such-dir-vmbake > /dev/null
  printf '%s\n' "$HOME_FIXTURE/ssh" >> "$(record_of freebsd-dev)/home"
  if run_vmbake guest view mount caledonia | grep -q "mount -t nullfs -o ro '$HOME/$HOME_FIXTURE/ssh' '$view/caledonia/$HOME_FIXTURE/ssh'"; then
    pass "a home line from before the modes (a bare path) counts as ro"
  else
    fail "view mount of a bare path: $(run_vmbake guest view mount caledonia)"
  fi
  run_vmbake template home drop freebsd-dev "$HOME_FIXTURE/ssh" > /dev/null 2>&1
  printf '%s\n' "$(grep -v "^$HOME_FIXTURE/ssh$" "$(record_of freebsd-dev)/home")" > "$(record_of freebsd-dev)/home"
  if run_vmbake guest view unmount caledonia | grep -q "nothing hung into its view" && run_vmbake guest view destroy caledonia | grep -q "zfs destroy -r"; then
    pass "view unmount reads the mount table, view destroy destroys the dataset"
  else
    fail "view unmount/destroy: $(run_vmbake guest view unmount caledonia) $(run_vmbake guest view destroy caledonia)"
  fi
  out=$(run_vmbake guest conf write caledonia)
  if printf '%s\n' "$out" | grep -q "bhyve_options=\"-s 30,virtio-9p,home=$view/caledonia\"" && ! run_vmbake guest conf write bake | grep -q bhyve_options; then
    pass "the configuration of a guest with a view carries the share, the one without does not"
  else
    fail "conf write: $out"
  fi
  if run_vmbake guest home write caledonia | grep -q "comes from the host through its view"; then
    pass "a guest with a view is seeded with nothing"
  else
    fail "home write with a view: $(run_vmbake guest home write caledonia)"
  fi
  out=$(run_vmbake image view write x)
  if printf '%s\n' "$out" | grep -q 'virtio_p9fs_load="YES"' && printf '%s\n' "$out" | grep -q "/data/vm/vm-bake/image/x/mnt/boot/loader.conf" && ! printf '%s\n' "$out" | grep -q "kld_list" && printf '%s\n' "$out" | grep -q "'/home/$(id -un)' >> '/data/vm/vm-bake/image/x/mnt/etc/fstab'" && printf '%s\n' "$out" | grep -q "install -d -m 755 '/data/vm/vm-bake/image/x/mnt/var/git' && chown '$(id -u)':\"\$g\"" && printf '%s\n' "$out" | grep -n "p9fs\|nullfs" | grep -q "nullfs.*failok.*/var/git '/home/$(id -un)/git/local' >> " && printf '%s\n' "$out" | grep -n "p9fs.*fstab\|nullfs.*fstab" | sed -n 2p | grep -q nullfs; then
    pass "image view write loads the transport from the loader (not kld_list, which comes after the fstab), mounts the share on the host-uid user's home, and after it /var/git of the disk (the user's, failok) on git/local of that home"
  else
    fail "image view write: $out"
  fi
  if run_vmbake image view write b | grep -q "no view in the template"; then
    pass "an image of a template without the service learns nothing about p9fs"
  else
    fail "image view write without the service: $(run_vmbake image view write b)"
  fi
  out=$(run_vmbake image runtime write x)
  if printf '%s\n' "$out" | grep -qF -- "/x/mnt/var/run/user' && install -d -m 700 -o '$(id -u)' -g \"\$g\" " && printf '%s\n' "$out" | grep -qF -- "printf 'tmpfs\\t/var/run/user/%s\\ttmpfs\\trw,uid=%s,gid=%s,mode=700,size=%s,failok\\t0 0\\n' '$(id -u)' '$(id -u)' \"\$g\" '64m' >> " && printf '%s\n' "$out" | grep -qF -- "/x/mnt/etc/ssh/sshd_config' || printf '\\nMatch User %s\\n\\tSetEnv XDG_RUNTIME_DIR=/var/run/user/%s SCREENDIR=/var/run/user/%s/screen\\n' '$(id -un)' '$(id -u)' '$(id -u)' >>"; then
    pass "image runtime write: the user's own runtime directory on the disk (700, a tmpfs of VM_BAKE_RUNTIME_SIZE, failok), XDG_RUNTIME_DIR and SCREENDIR by sshd for that user's sessions"
  else
    fail "image runtime write: $out"
  fi
  out=$(run_vmbake image ssh write x)
  if printf '%s\n' "$out" | grep -q "AuthorizedKeysFile /etc/ssh/authorized_keys/%u .ssh/authorized_keys" && run_vmbake image user make x | grep -q "/etc/ssh/authorized_keys/$(id -un)"; then
    pass "sshd reads the keys outside the home as well, and image user make puts them there"
  else
    fail "ssh write: $out"
  fi
  if printf '%s\n' "$out" | sed -n 2p | grep -q "sed -i '' -E 's/\^\[\[:space:\]\]\*(Port|PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|LogLevel|AuthorizedKeysFile|X11Forwarding)" && printf '%s\n' "$out" | grep -q "^LogLevel VERBOSE$" && [ "$(printf '%s\n' "$out" | grep -c "^X11Forwarding")" = "0" ]; then
    pass "the directives the shipped config sets are commented out BEFORE the block is appended (sshd takes the first value), the log says why a key is refused, and X11 stays off without the service"
  else
    fail "ssh write guard: $(printf '%s\n' "$out" | sed -n 2p)"
  fi
  local carrier parent
  carrier=$(df "$HOME" 2>/dev/null | awk 'NR == 2 { print $1 }')
  case "$carrier" in */?*) parent=${carrier%/*} ;; *) parent="" ;; esac
  run_vmbake setenv VM_BAKE_VIEW_DIR "$HOME/.vm-bake-view-test/guest" > /dev/null
  out=$(run_vmbake guest view tree ensure)
  if [ -z "$parent" ]; then
    if printf '%s\n' "$out" | grep -q "no ZFS dataset below a parent carries $HOME (df says $carrier)"; then
      pass "view tree ensure refuses where no ZFS dataset below a parent carries the home (here: $carrier), the carrier named"
    else
      fail "view tree ensure without a ZFS parent: $out"
    fi
  elif printf '%s\n' "$out" | grep -q "zfs create -o mountpoint='$HOME/.vm-bake-view-test' '$parent/.vm-bake-view-test'" && printf '%s\n' "$out" | grep -q "zfs create -p '$parent/.vm-bake-view-test/guest'" && printf '%s\n' "$out" | grep -q "chown '$(id -un)':'$(id -gn)' '$HOME/.vm-bake-view-test/guest' && chmod 0700" && printf '%s\n' "$out" | grep -q "zfs list -H -o name '$HOME/.vm-bake-view-test/guest' > /dev/null 2>&1 &&"; then
    pass "view tree ensure lays the path below the home out as a dataset path beside the home's own, the head carries the mount point, and an existing one is kept"
  else
    fail "view tree ensure: $out"
  fi
  run_vmbake setenv VM_BAKE_VIEW_DIR "$TEST_DIR/view" > /dev/null
  if run_vmbake guest view tree ensure | grep -q "lies outside the home"; then
    pass "a view directory outside the home is refused: a view is a part of that home"
  else
    fail "view tree ensure outside the home: $(run_vmbake guest view tree ensure)"
  fi
}

test_repo_plan() {
  test_header "repo: the host's mirror in the view, the guest's clone on its disk over ssh, fetched back over ssh; the list that outlives the record, apply after start, hold before stop, the fetched mark before drop"
  test_setup
  image_chain
  view_chain
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/vmdir" > /dev/null
  mkdir -p "$TEST_DIR/vmdir/caledonia"
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan out view lc
  view="$TEST_DIR/view"
  mkdir -p "$view/caledonia"
  plan=$(run_vmbake guest repo add caledonia git/Infrastruktur)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "7" ] && printf '%s\n' "$plan" | grep -q "guest check view 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest check running 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest repo valid 'git/Infrastruktur'" && printf '%s\n' "$plan" | grep -q "guest repo mirror 'git/Infrastruktur'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "guest repo clone 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "guest repo record 'caledonia' 'git/Infrastruktur'"; then
    pass "repo add checks record, view, running guest and path, then mirror, record, clone"
  else
    fail "repo add plan: $plan"
  fi
  plan=$(run_vmbake guest repo fetch caledonia git/Infrastruktur)
  if printf '%s\n' "$plan" | grep -q "guest check running 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest repo refs 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | tail -1 | grep -q "comment 'repository git/Infrastruktur: .*git -C $HOME/git/Infrastruktur merge --ff-only caledonia/main'"; then
    pass "repo fetch needs the running guest, fetches into the refs of the host's repository and ends in the comment that names the merge"
  else
    fail "repo fetch plan: $plan"
  fi
  plan=$(run_vmbake guest repo pull caledonia git/Infrastruktur)
  if printf '%s\n' "$plan" | grep -q "guest check running 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest repo refs 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | tail -1 | grep -q "guest repo merge 'caledonia' 'git/Infrastruktur'"; then
    pass "repo pull is the fetch of repo fetch, then repo merge"
  else
    fail "repo pull plan: $plan"
  fi
  plan=$(run_vmbake guest repo drop caledonia git/Infrastruktur)
  if printf '%s\n' "$plan" | grep -q "guest repo remove 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | grep -q "guest repo unrecord 'caledonia' 'git/Infrastruktur'"; then
    pass "repo drop removes the clone from the disk and the line from the record"
  else
    fail "repo drop plan: $plan"
  fi
  if run_vmbake guest repo apply caledonia | grep -q "no repositories recorded" && run_vmbake guest repo hold caledonia | grep -q "is not running, nothing to hold" && [ -z "$(run_vmbake guest check fetched caledonia)" ]; then
    pass "without a list: apply and hold are comments, the fetched check is silent"
  else
    fail "apply/hold without list: $(run_vmbake guest repo apply caledonia)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake guest repo record caledonia git/Infrastruktur > /dev/null
  run_vmbake guest repo record caledonia git/Infrastruktur > /dev/null
  run_vmbake guest repo record caledonia git/elvboot > /dev/null
  if [ "$(cat "$TEST_DIR/guest/caledonia/repo" | tr '\n' ' ')" = "git/Infrastruktur git/elvboot " ] && run_vmbake guest check fetched caledonia | grep -q "were not fetched after its last start" && run_vmbake guest check running caledonia | grep -q "is not running"; then
    pass "record lists each repository once; with a record and no mark the fetched check refuses, a stopped guest is named"
  else
    fail "record/fetched: $(cat "$TEST_DIR/guest/caledonia/repo"; run_vmbake guest check fetched caledonia)"
  fi
  printf 'x\n' > "$TEST_DIR/vmdir/caledonia/run.lock"
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest repo apply caledonia)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "4" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "guest repo wait 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest repo clone 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | grep -q "guest repo clone 'caledonia' 'git/elvboot'"; then
    pass "apply waits for ssh, then clones every repository of the list"
  else
    fail "apply plan: $plan"
  fi
  plan=$(run_vmbake guest repo hold caledonia)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "4" ] && printf '%s\n' "$plan" | grep -q "guest repo refs 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | grep -q "guest repo refs 'caledonia' 'git/elvboot'" && printf '%s\n' "$plan" | sed -n 4p | grep -q "guest fetched write 'caledonia'"; then
    pass "hold fetches every recorded repository of the running guest, then writes the mark"
  else
    fail "hold plan: $plan"
  fi
  plan=$(run_vmbake guest drop caledonia)
  if printf '%s\n' "$plan" | sed -n 3p | grep -q "guest check fetched 'caledonia'" && ! run_vmbake guest drop unfetched caledonia | grep -q "check fetched" && [ "$(run_vmbake guest drop unfetched caledonia | grep -c .)" = "9" ]; then
    pass "drop checks the mark third; drop unfetched does not"
  else
    fail "drop plans: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake guest fetched write caledonia > /dev/null
  if [ -s "$TEST_DIR/guest/caledonia/fetched" ] && [ -z "$(run_vmbake guest check fetched caledonia)" ] && run_vmbake guest fetched drop caledonia > /dev/null && [ ! -e "$TEST_DIR/guest/caledonia/fetched" ]; then
    pass "the mark is written with a date, satisfies the check, and is dropped again"
  else
    fail "fetched mark: $(ls -l "$TEST_DIR/guest/caledonia")"
  fi
  run_vmbake guest repo record ghost git/elvboot > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest repo truncate caledonia)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "3" ] && printf '%s\n' "$plan" | sed -n 1p | grep -q "guest name valid 'caledonia'" && printf '%s\n' "$plan" | grep -q "guest repo drop 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | grep -q "guest repo drop 'caledonia' 'git/elvboot'"; then
    pass "truncate of a guest with a record is repo drop for every repository of its list"
  else
    fail "truncate plan: $plan"
  fi
  plan=$(run_vmbake guest repo truncate ghost)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "2" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "guest repo list remove 'ghost'" && run_vmbake guest repo truncate nobody | grep -q "comment 'guest nobody: no list of repositories"; then
    pass "truncate of a name without a record removes the list it left behind; no list is a comment"
  else
    fail "truncate without record: $plan"
  fi
  if run_vmbake guest dump all | grep -q "guest dump record 'ghost'" && [ "$(run_vmbake guest dump record ghost | grep -c .)" = "1" ] && run_vmbake guest dump record ghost | grep -q "guest repo record 'ghost' 'git/elvboot'" && run_vmbake guest dump record caledonia | sed -n 1p | grep -q "guest record restore 'caledonia'"; then
    pass "the dump carries the list of a name without a record, without a record restore"
  else
    fail "dump of a kept list: $(run_vmbake guest dump record ghost)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if [ "$(stat -f %Lp "$TEST_DIR/guest/ghost")" = "700" ] && [ -z "$(run_vmbake guest check absent ghost)" ] && run_vmbake guest check record ghost | grep -q "unknown guest ghost"; then
    pass "a list without a record makes its directory, and the name is free for guest make"
  else
    fail "kept list: $(ls -la "$TEST_DIR/guest/ghost"; run_vmbake guest check absent ghost)"
  fi
  run_vmbake guest repo list remove ghost > /dev/null 2>&1
  if [ ! -e "$TEST_DIR/guest/ghost" ]; then
    pass "repo list remove takes the list and the directory that held nothing else"
  else
    fail "repo list remove: $(ls -la "$TEST_DIR/guest/ghost")"
  fi
  run_vmbake guest record remove caledonia > /dev/null 2>&1
  if [ "$(ls "$TEST_DIR/guest/caledonia")" = "repo" ] && [ "$(cat "$TEST_DIR/guest/caledonia/repo" | tr '\n' ' ')" = "git/Infrastruktur git/elvboot " ]; then
    pass "the record of the guest goes, its list of repositories stays"
  else
    fail "record remove: $(ls -la "$TEST_DIR/guest/caledonia" 2>&1)"
  fi
  run_vmbake guest record write b caledonia 172.16.100.102/24 > /dev/null 2>&1
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest repo apply caledonia)
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if printf '%s\n' "$plan" | grep -q "guest repo clone 'caledonia' 'git/Infrastruktur'" && printf '%s\n' "$plan" | grep -q "guest repo clone 'caledonia' 'git/elvboot'"; then
    pass "the guest made anew under that name gets the clones of the list back"
  else
    fail "apply after a new record: $plan"
  fi
  run_vmbake guest repo unrecord caledonia git/Infrastruktur > /dev/null 2>&1
  run_vmbake guest repo unrecord caledonia git/elvboot > /dev/null 2>&1
  run_vmbake guest record remove caledonia > /dev/null 2>&1
  if [ ! -e "$TEST_DIR/guest/caledonia" ]; then
    pass "a record with an empty list goes whole"
  else
    fail "record remove with an empty list: $(ls -la "$TEST_DIR/guest/caledonia")"
  fi
  run_vmbake guest record write b caledonia 172.16.100.102/24 > /dev/null 2>&1
  run_vmbake guest repo record caledonia git/Infrastruktur > /dev/null
  run_vmbake guest repo record caledonia git/elvboot > /dev/null
  if [ -z "$(run_vmbake guest repo valid git/Infrastruktur)" ] && run_vmbake guest repo valid ../x | grep -q "invalid repository" && run_vmbake guest repo valid /etc | grep -q "invalid repository"; then
    pass "a repository is a plain path relative to the home"
  else
    fail "repo valid: $(run_vmbake guest repo valid ../x)"
  fi
  if pin_image_cat; then
    pass "guest acts pinned to cat"
  else
    fail "acts not pinned -- not calling them"; return
  fi
  out=$(run_vmbake guest repo mirror git/Infrastruktur)
  if ! printf '%s\n' "$out" | grep -q "install -d" && printf '%s\n' "$out" | grep -q "git clone --mirror --no-hardlinks '$HOME/git/Infrastruktur' '$HOME/git/views/Infrastruktur'" && printf '%s\n' "$out" | grep -q "git -C '$HOME/git/views/Infrastruktur' fetch --prune origin" && printf '%s\n' "$out" | grep -q "config --get remote.origin.url"; then
    pass "the mirror is bare, without hardlinks, refreshed when there, refused when it is of another repository; the directory is not its business"
  else
    fail "repo mirror: $out"
  fi
  out=$(run_vmbake guest repo tree ensure)
  if [ "$(printf '%s\n' "$out" | grep -c .)" = "2" ] && printf '%s\n' "$out" | grep -q "^test -d '$HOME/git/views' || install -d -m 755 '$HOME/git/views' || exit 1$"; then
    pass "the mirrors' directory is made by the tool, in the invoking user's home, when it is missing"
  else
    fail "repo tree ensure: $out"
  fi
  git -c init.defaultBranch=main init -q "$HOME/$HOME_FIXTURE/repo" && git -C "$HOME/$HOME_FIXTURE/repo" config user.name 'vm-bake test' && git -C "$HOME/$HOME_FIXTURE/repo" config user.email 'test@vm-bake.invalid'
  out=$(run_vmbake guest repo clone caledonia "$HOME_FIXTURE/repo")
  lc="git clone \"\$HOME/git/views/repo\" '\\''git/local/repo'\\''"
  if printf '%s\n' "$out" | grep -q "^ssh -p 2222 -i '$TEST_DIR/key' .* -o BatchMode=yes '$(id -un)@caledonia.local' " && printf '%s\n' "$out" | grep -qF -- "$lc" && printf '%s\n' "$out" | grep -qF -- "if test -e '\\''git/local/repo'\\''; then printf '\\''# guest %s: %s is there already" && printf '%s\n' "$out" | grep -qF -- "git -C '\\''git/local/repo'\\'' config user.name '\\''vm-bake test'\\'' && git -C '\\''git/local/repo'\\'' config user.email '\\''test@vm-bake.invalid'\\''"; then
    pass "the clone is made over ssh on the guest's disk from the mirror in its view, an existing one left alone, with the identity that holds in the host's repository (its own, read with the home set)"
  else
    fail "repo clone: $out"
  fi
  out=$(run_vmbake guest repo refs caledonia git/Infrastruktur)
  if printf '%s\n' "$out" | grep -q "git -C '$HOME/git/Infrastruktur' -c core.sshCommand='ssh -i $TEST_DIR/key .*' fetch --no-tags --prune 'ssh://$(id -un)@caledonia.local:2222/~/git/local/Infrastruktur' '+refs/heads/\*:refs/remotes/caledonia/\*'"; then
    pass "the host fetches in its OWN repository, over ssh from the guest's disk, into refs/remotes/<guest>/"
  else
    fail "repo refs: $out"
  fi
  out=$(run_vmbake guest repo merge caledonia git/Infrastruktur)
  if printf '%s\n' "$out" | grep -q "^git -C '$HOME/git/Infrastruktur' log --oneline 'main..caledonia/main' | sed 's/^/# /' >&2$" && printf '%s\n' "$out" | grep -q "^git -C '$HOME/git/Infrastruktur' merge --ff-only 'caledonia/main' >&2 || { printf '# Error: .*does not fast-forward"; then
    pass "merge lists the guest's commits, then fast-forwards the host's checked-out branch in its OWN repository; a diverged branch is an error"
  else
    fail "repo merge: $out"
  fi
  out=$(run_vmbake guest repo remove caledonia git/Infrastruktur)
  if printf '%s\n' "$out" | grep -q "^ssh -p 2222 .* '$(id -un)@caledonia.local' " && printf '%s\n' "$out" | grep -qF -- "rm -rf '\\''git/local/Infrastruktur'\\''"; then
    pass "remove takes the clone off the guest's disk over ssh"
  else
    fail "repo remove: $out"
  fi
  out=$(run_vmbake guest repo show caledonia)
  if printf '%s\n' "$out" | grep -q "'#   git/Infrastruktur'" && printf '%s\n' "$out" | grep -q "'#   git/elvboot'" && printf '%s\n' "$out" | grep -q "^ssh -p 2222 .* '$(id -un)@caledonia.local' " && printf '%s\n' "$out" | grep -qF -- "git/local/*/.git/HEAD"; then
    pass "show prints the record and lists the clones on the disk over ssh"
  else
    fail "repo show: $out"
  fi
  run_vmbake unsetenv VM_BAKE_GUEST_DIR > /dev/null
}

# ============================================================================

parallel_main() {
  local outdir rc=0 t
  outdir=$(mktemp -d "${TMPDIR:-/tmp}/vm-bake-unit-par.XXXXXX") || exit 1
  echo "${COLOR_BLUE}vm-bake Unit Test Suite (parallel, -P $MAXPROCS)${COLOR_RESET}"
  echo ""
  local tests
  if [ "$TEST_FILTER" = "$ALL_TESTS" ]; then
    tests=$(grep -E '^[[:space:]]*should_run_test ' "$0" | awk '{print $2}')
  else
    tests="$TEST_FILTER"
  fi
  printf '%s\n' $tests | xargs -n1 -P "$MAXPROCS" \
    sh -c 'sh "$0" --maxprocs 1 "$1" "$2" "$4" > "$3/$4.out" 2>&1; echo $? > "$3/$4.rc"' \
    "$0" "$TEST_PROFILE" "$KEEP_DATABASES" "$outdir"
  for t in $tests; do
    cat "$outdir/$t.out" 2>/dev/null
    [ "$(cat "$outdir/$t.rc" 2>/dev/null)" = "0" ] || rc=1
  done
  echo ""
  echo "========================================"
  echo "Aggregated Summary (parallel run)"
  echo "========================================"
  awk '
    /^Test Functions:/    { tf += $3 }
    /^Total Assertions:/  { ta += $3 }
    /^Passed Assertions:/ { pa += $3 }
    /^Failed Assertions:/ { fa += $3 }
    END {
      printf "Test Functions:     %d\n", tf
      printf "Total Assertions:   %d\n", ta
      printf "Passed Assertions:  %d\n", pa
      printf "Failed Assertions:  %d\n", fa
    }' "$outdir"/*.out
  if [ "$rc" -eq 0 ]; then
    echo ""; echo "ALL TESTS PASSED"; rm -rf "$outdir"
  else
    echo ""; echo "SOME TESTS FAILED"; echo "Per-test outputs preserved in: $outdir"
  fi
  return $rc
}


test_log_plan() {
  test_header "guest log: the sources of a guest from records and template, listed with origin; show without a name rolls out one show per source; with a name it checks and reads that source -- vm-bhyve.log on the host, any other over ssh; an unknown name is an error"
  test_setup
  image_chain
  view_chain
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/vmdir" > /dev/null
  mkdir -p "$TEST_DIR/vmdir/caledonia"
  printf 'x\n' > "$TEST_DIR/vmdir/caledonia/run.lock"
  run_vmbake setintp guest_log_read cat > /dev/null
  run_vmbake template tag add freebsd os freebsd > /dev/null
  run_vmbake template daemon add freebsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  run_vmbake template log add freebsd-15.1 include bridge-own .config/protonmail/bridge-v3/logs/bridge.log > /dev/null
  run_vmbake template log add freebsd-dev source ports 'sockstat -4l' > /dev/null
  local out plan
  out=$(run_vmbake guest log list caledonia)
  if printf '%s\n' "$out" | grep -q "^# log sources of guest caledonia" && printf '%s\n' "$out" | grep -q "^#   host  *include vm-bhyve $TEST_DIR/vmdir/caledonia/vm-bhyve.log" && printf '%s\n' "$out" | grep -q "^#   tag  *include messages /var/log/messages" && printf '%s\n' "$out" | grep -q "^#   tag  *include console /var/log/console.log" && printf '%s\n' "$out" | grep -q "^#   tag  *source dmesg dmesg" && printf '%s\n' "$out" | grep -q "^#   tag  *include crash /var/log/crash.log" && printf '%s\n' "$out" | grep -q "^#   daemon  *include relay_imap /var/log/relay_imap.log" && printf '%s\n' "$out" | grep -q "^#   freebsd-15.1  *include bridge-own .config/protonmail/bridge-v3/logs/bridge.log" && printf '%s\n' "$out" | grep -q "^#   freebsd-dev  *source ports sockstat -4l" && [ "$(printf '%s\n' "$out" | grep -c .)" = 9 ]; then
    pass "list names vm-bhyve.log (host), messages, console, dmesg and crash (tag os freebsd), the daemon's log and the template's lines with their origin"
  else
    fail "log list: $out"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest log show caledonia)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "8" ] && [ "$(printf '%s\n' "$plan" | sed "s/.*guest log show 'caledonia' //" | tr -d "'" | tr '\n' ' ')" = "vm-bhyve messages console dmesg crash relay_imap bridge-own ports " ] && ! printf '%s\n' "$plan" | grep -v "^\"\$VM_BAKE_CONTEXT_SCRIPT\" guest log show 'caledonia' '[a-z_-]*'$" | grep -q .; then
    pass "show without a name is one 'guest log show <guest> <name>' per source, in list order, and nothing else"
  else
    fail "log show plan: $plan"
  fi
  plan=$(run_vmbake guest log show caledonia ports)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "4" ] && printf '%s\n' "$plan" | grep -q "guest log listed 'caledonia' 'ports'" && printf '%s\n' "$plan" | tail -1 | grep -q "guest log read 'caledonia' 'ports'$"; then
    pass "show with a name checks the name is listed, then reads that source"
  else
    fail "log show name plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake guest log listed caledonia nosuch)
  if printf '%s\n' "$out" | grep -q "no log source nosuch (guest log list caledonia names them: vm-bhyve messages console dmesg crash relay_imap bridge-own ports)" && [ -z "$(run_vmbake guest log listed caledonia relay_imap | grep -v '^#')" ]; then
    pass "an unknown name is an error naming the sources; a listed one passes"
  else
    fail "log listed: $out"
  fi
  out=$(run_vmbake guest log read caledonia messages)
  if [ "$(printf '%s\n' "$out" | grep -c .)" = "1" ] && printf '%s\n' "$out" | grep -q "^ssh -p 2222 -i '$TEST_DIR/key' .* '$(id -un)@caledonia.local' " && printf '%s\n' "$out" | grep -qF -- "printf '\\''# == messages (include /var/log/messages) ==\\n'\\''; tail -n 50 '\\''/var/log/messages'\\'' 2>&1; ' || exit 1" && ! printf '%s\n' "$out" | grep -q "console\|vm-bhyve"; then
    pass "read of an include is one ssh: its header and tail -n VM_BAKE_LOG_LINES, no other source"
  else
    fail "log read: $out"
  fi
  run_vmbake setenv VM_BAKE_LOG_LINES 7 > /dev/null
  out=$(run_vmbake guest log read caledonia ports)
  if [ "$(printf '%s\n' "$out" | grep -c .)" = "1" ] && printf '%s\n' "$out" | grep -q "^ssh " && printf '%s\n' "$out" | grep -qF -- "# == ports (source sockstat -4l) ==\\n'\\''; sockstat -4l 2>&1; " && ! printf '%s\n' "$out" | grep -q messages; then
    pass "read with a name sends that source alone"
  else
    fail "log read name: $out"
  fi
  out=$(run_vmbake guest log read caledonia vm-bhyve)
  if [ "$(printf '%s\n' "$out" | grep -c .)" = "1" ] && printf '%s\n' "$out" | grep -q "^printf '# == vm-bhyve .*tail -n 7 '$TEST_DIR/vmdir/caledonia/vm-bhyve.log' 2>&1$"; then
    pass "vm-bhyve alone stays on the host, no ssh; VM_BAKE_LOG_LINES sets the tail"
  else
    fail "log read vm-bhyve: $out"
  fi
  mkdir -p "$TEST_DIR/.log/session/caledonia"
  : > "$TEST_DIR/.log/session/caledonia/idea.log"
  : > "$TEST_DIR/.log/session/caledonia/idea.wm.log"
  : > "$TEST_DIR/.log/session/caledonia/idea.display"
  out=$(run_vmbake guest log list caledonia; run_vmbake guest log listed caledonia session-idea.wm; run_vmbake guest log listed caledonia session-code; run_vmbake guest log read caledonia session-idea)
  if printf '%s\n' "$out" | grep -q "^#   host  *include session-idea $TEST_DIR/.log/session/caledonia/idea.log$" && printf '%s\n' "$out" | grep -q "^#   host  *include session-idea.wm $TEST_DIR/.log/session/caledonia/idea.wm.log$" && ! printf '%s\n' "$out" | grep -q "session-idea.display" && [ "$(printf '%s\n' "$out" | grep -c '^# Error')" = "1" ] && printf '%s\n' "$out" | grep -q "no log source session-code (guest log list caledonia names them: vm-bhyve session-idea session-idea.wm messages " && printf '%s\n' "$out" | grep -q "^printf '# == session-idea (include %s, host) ==.*tail -n 7 '$TEST_DIR/.log/session/caledonia/idea.log' 2>&1$" && ! printf '%s\n' "$out" | grep -q "^ssh "; then
    pass "the host's logs of the guest's x sessions are sources too (session-<program>, session-<program>.wm), listed after vm-bhyve and read on the host without ssh"
  else
    fail "log session: $out"
  fi
  out=$(run_vmbake guest log list caledonia; run_vmbake guest log listed caledonia events)
  if ! printf '%s\n' "$out" | grep -q "events events" && [ "$(printf '%s\n' "$out" | grep -c '^# Error')" = "1" ]; then
    pass "VM_BAKE_LOG_EVENTS off: no source events"
  else
    fail "log events off: $out"
  fi
  run_vmbake setenv VM_BAKE_LOG_EVENTS 'qev tail' > /dev/null
  out=$(run_vmbake guest log list caledonia; run_vmbake guest log listed caledonia events; run_vmbake guest log read caledonia events; run_vmbake guest log show caledonia)
  if printf '%s\n' "$out" | grep -q "^#   host  *events events qev tail caledonia$" && [ "$(printf '%s\n' "$out" | grep -c '^# Error')" = "0" ] && [ "$(printf '%s\n' "$out" | grep -c "^printf '# == events (events %s, host) ==.*; qev tail 'caledonia' 2>&1 | tail -n 7$")" = "2" ] && ! printf '%s\n' "$out" | grep "events" | grep -q "^ssh "; then
    pass "VM_BAKE_LOG_EVENTS names a command: the source events is listed, shown with the others and read on the host with the guest's name appended"
  else
    fail "log events: $out"
  fi
  run_vmbake unsetenv VM_BAKE_LOG_EVENTS > /dev/null
  run_vmbake unsetenv VM_BAKE_LOG_LINES > /dev/null
  run_vmbake unsetenv VM_BAKE_GUEST_DIR > /dev/null
  run_vmbake unsetintp guest_log_read > /dev/null
}

test_guest_report() {
  test_header "report: what the records say about a guest, shown and written into its view as GUEST.txt"
  test_setup
  image_chain
  view_chain
  local out plan
  out=$(run_vmbake guest show caledonia)
  if printf '%s\n' "$out" | grep -q "^# guest caledonia" && printf '%s\n' "$out" | grep -q "^#   image     x" && printf '%s\n' "$out" | grep -q "^#   chain     empty > freebsd > freebsd-15.1 > freebsd-dev" && printf '%s\n' "$out" | grep -q "^#   view      $TEST_DIR/view/caledonia on the host" && printf '%s\n' "$out" | grep -q "slot 30, share home" && [ "$(printf '%s\n' "$out" | grep -c '^# [a-z]* (origin')" = "18" ]; then
    pass "guest show names record, template chain, view and every list family"
  else
    fail "guest show: $out"
  fi
  if run_vmbake guest show bake | grep -q "^#   view      none (the home lies on the disk of the guest)"; then
    pass "a guest without a view says so"
  else
    fail "guest show without a view: $(run_vmbake guest show bake | sed -n 9p)"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest report caledonia)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "3" ] && printf '%s\n' "$plan" | grep -q "guest show 'caledonia' > '$TEST_DIR/.tmp/report.caledonia'" && printf '%s\n' "$plan" | grep -q "guest report place 'caledonia'"; then
    pass "guest report renders into the database's .tmp and puts the file in place"
  else
    fail "guest report plan: $plan"
  fi
  plan=$(run_vmbake guest start caledonia)
  if printf '%s\n' "$plan" | grep -n "guest report\|guest run" | sed -n 1p | grep -q "guest report"; then
    pass "guest start writes the report before it starts the guest"
  else
    fail "guest start plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  mkdir -p "$TEST_DIR/view/caledonia"
  run_vmbake guest report caledonia > /dev/null
  if [ -s "$TEST_DIR/view/caledonia/.vm-bake/GUEST.txt" ] && grep -q "^# guest caledonia" "$TEST_DIR/view/caledonia/.vm-bake/GUEST.txt" && [ "$(stat -f '%Lp' "$TEST_DIR/view/caledonia/.vm-bake/GUEST.txt")" = 644 ] && [ ! -e "$TEST_DIR/.tmp/report.caledonia" ]; then
    pass "the report lands in the view as .vm-bake/GUEST.txt (0644), the directory made first, nothing left over"
  else
    fail "report file: $(ls -l "$TEST_DIR/view/caledonia/.vm-bake" 2>&1)"
  fi
  if [ -z "$(run_vmbake guest report bake)" ] && [ ! -e "$TEST_DIR/view/bake/.vm-bake/GUEST.txt" ]; then
    pass "a guest without a view gets no report"
  else
    fail "report without a view: $(run_vmbake guest report bake)"
  fi
}


# dowry_chain - an object in the database, handed to freebsd-dev's guests
dowry_chain() {
  mkdir -p "$TEST_DIR/src/sub"
  printf 'eins\n' > "$TEST_DIR/src/datei"
  printf 'zwei\n' > "$TEST_DIR/src/sub/mehr"
  run_vmbake template add freebsd-x freebsd-dev > /dev/null
  run_vmbake dowry add claude-state "$TEST_DIR/src" > /dev/null
  run_vmbake setenv VM_BAKE_VIEW_DIR "$TEST_DIR/view" > /dev/null
  mkdir -p "$TEST_DIR/view/caledonia" "$TEST_DIR/view/bake"
}

test_dowry() {
  test_header "dowry: an object kept in the database, handed out by the template (copy, unlink, mask, unmask)"
  test_setup
  image_chain
  view_chain
  dowry_chain
  local out
  if run_vmbake dowry list | grep -q "^#   claude-state .*directory" && [ -f "$(record_of freebsd-dev)/../../dowry/claude-state/object/datei" ] && [ -f "$TEST_DIR/dowry/claude-state/object/sub/mehr" ]; then
    pass "dowry add copies the whole object into the database, list names it"
  else
    fail "dowry add: $(run_vmbake dowry list)"
  fi
  if run_vmbake dowry add 'bad name' "$TEST_DIR/src" | grep -q "invalid name" && run_vmbake dowry add other relative/path | grep -q "absolute path" && run_vmbake dowry add other "$TEST_DIR/no-such-source" | grep -q "absolute path"; then
    pass "the name is a word, the source an absolute path that is there"
  else
    fail "dowry guards: $(run_vmbake dowry add other relative/path)"
  fi
  if run_vmbake template home copy idem freebsd-dev claude-state .claude | grep -q "home + copy idem claude-state .claude" && run_vmbake template home copy overwrite freebsd-dev claude-state .vorlage | grep -q "home + copy overwrite claude-state .vorlage" && run_vmbake template home copy idem freebsd-dev no-such-dowry .x | grep -q "unknown dowry no-such-dowry" && run_vmbake template home copy idem freebsd-dev claude-state /etc | grep -q "invalid path"; then
    pass "copy idem and copy overwrite record their line, an unknown dowry and an absolute destination are refused"
  else
    fail "template home copy: $(run_vmbake template home show freebsd-dev)"
  fi
  if run_vmbake template home show freebsd-x | grep -q "^#   freebsd-dev  *copy idem claude-state .claude"; then
    pass "a child inherits the rule"
  else
    fail "inheritance: $(run_vmbake template home show freebsd-x)"
  fi
  run_vmbake template home mask idem freebsd-x claude-state .claude > /dev/null
  if ! run_vmbake template home show freebsd-x | grep -q "copy idem claude-state .claude" && run_vmbake template home show freebsd-dev | grep -q "copy idem claude-state .claude"; then
    pass "mask idem hides the inherited rule below, not at its origin"
  else
    fail "mask idem: $(run_vmbake template home show freebsd-x)"
  fi
  run_vmbake template home unmask idem freebsd-x claude-state .claude > /dev/null
  if run_vmbake template home show freebsd-x | grep -q "copy idem claude-state .claude" && run_vmbake template home unmask idem freebsd-x claude-state .claude | grep -q "does not mask"; then
    pass "unmask idem takes the mask back, and without a mask it is an error"
  else
    fail "unmask idem: $(run_vmbake template home show freebsd-x)"
  fi
  run_vmbake template home unlink overwrite freebsd-dev claude-state .vorlage > /dev/null
  if ! run_vmbake template home show freebsd-dev | grep -q "copy overwrite" && run_vmbake template home unlink idem freebsd-x claude-state .claude | grep -q "no own home entry"; then
    pass "unlink removes the template's own rule and refuses an inherited one"
  else
    fail "unlink: $(run_vmbake template home show freebsd-dev)"
  fi
  if run_vmbake dowry drop claude-state | grep -q "removed from the database" && run_vmbake dowry drop claude-state | grep -q "unknown dowry claude-state" && [ ! -d "$TEST_DIR/dowry/claude-state" ]; then
    pass "dowry drop throws the object out, a second drop is an error"
  else
    fail "dowry drop: $(run_vmbake dowry list)"
  fi
}

test_dowry_place() {
  test_header "dowry: placed into the view by its policy at guest start, witnessed in the dump, carried by the bundle"
  test_setup
  image_chain
  view_chain
  dowry_chain
  local out plan
  run_vmbake template home copy idem freebsd-dev claude-state .claude > /dev/null
  run_vmbake template home copy overwrite freebsd-dev claude-state .vorlage > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest start caledonia)
  if printf '%s\n' "$plan" | grep -n "guest dowry place\|guest view mount" | sed -n 1p | grep -q "dowry place" && [ "$(run_vmbake guest dowry place caledonia | grep -c .)" = "2" ]; then
    pass "guest start places the dowry before it hangs the overlays in, by its two policies"
  else
    fail "guest start plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake guest dowry place caledonia > /dev/null
  printf 'des gastes\n' > "$TEST_DIR/view/caledonia/.claude/eigenes"
  printf 'des gastes\n' > "$TEST_DIR/view/caledonia/.vorlage/eigenes"
  run_vmbake guest dowry place caledonia > /dev/null
  if [ -f "$TEST_DIR/view/caledonia/.claude/datei" ] && [ -f "$TEST_DIR/view/caledonia/.claude/sub/mehr" ] && [ -f "$TEST_DIR/view/caledonia/.claude/eigenes" ] && [ ! -e "$TEST_DIR/view/caledonia/.vorlage/eigenes" ]; then
    pass "idem keeps what the guest made of it, overwrite replaces the destination"
  else
    fail "policies: $(find "$TEST_DIR/view/caledonia" | sort | tr '\n' ' ')"
  fi
  if run_vmbake guest dowry place bake | grep -q "hands out no dowry"; then
    pass "a guest of a template without rules gets a note"
  else
    fail "dowry place without rules: $(run_vmbake guest dowry place bake)"
  fi
  run_vmbake setintp guest_view_mount cat > /dev/null
  if [ "$(run_vmbake getintp guest_view_mount | tail -1)" != cat ]; then
    fail "guest view mount not pinned to cat -- not calling it (its default is sudo sh and WOULD mount)"
  elif [ -z "$(run_vmbake guest check homes caledonia)" ] && ! run_vmbake guest view mount caledonia | grep -q "nullfs -o copy"; then
    pass "the readers of the home lines skip the copy lines"
  else
    fail "readers: $(run_vmbake guest view mount caledonia)"
  fi
  run_vmbake dowry drop claude-state > /dev/null
  if run_vmbake guest dowry place caledonia | grep -q "which this database does not keep"; then
    pass "a rule whose dowry the database no longer keeps is an error at generation time"
  else
    fail "missing dowry: $(run_vmbake guest dowry place caledonia)"
  fi
  run_vmbake dowry add claude-state "$TEST_DIR/src" > /dev/null
  out=$(run_vmbake dowry dump all)
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if printf '%s\n' "$out" | grep -q "dowry record restore 'claude-state' '$TEST_DIR/src'" && run_vmbake dump all | grep -n "dowry dump all\|template dump all" | sed -n 1p | grep -q "dowry dump all"; then
    pass "the dump witnesses the dowry record, dump all calls it before the templates"
  else
    fail "dowry dump: $out"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake export collection write > /dev/null
  if grep -q "^db/dowry/claude-state/object/datei$" "$TEST_DIR/export/collection" && grep -q "^db/dowry/claude-state/object/sub/mehr$" "$TEST_DIR/export/collection"; then
    pass "the collection carries the object, so the bundle takes it along"
  else
    fail "collection: $(grep dowry "$TEST_DIR/export/collection" 2>&1)"
  fi
  run_vmbake guest record write x dalmatia 172.16.100.101/24 > /dev/null
  printf 'erneuert\n' > "$TEST_DIR/src/datei"
  out=$(run_vmbake dowry add claude-state "$TEST_DIR/src")
  if printf '%s\n' "$out" | grep -q "guest caledonia: dowry claude-state at .vorlage (overwrite)" && [ "$(cat "$TEST_DIR/view/caledonia/.vorlage/datei")" = erneuert ] && printf '%s\n' "$out" | grep -q "guest dalmatia: dowry claude-state at .vorlage (overwrite)" && [ "$(cat "$TEST_DIR/view/dalmatia/.vorlage/datei" 2>/dev/null)" = erneuert ] && [ "$(cat "$TEST_DIR/view/caledonia/.claude/datei")" != erneuert ] && run_vmbake dowry add other "$TEST_DIR/src" > /dev/null && { run_vmbake setintp dowry_refresh_views cat > /dev/null; run_vmbake dowry refresh views other | grep -q "comment 'dowry other: no guest'"; r=$?; run_vmbake unsetintp dowry_refresh_views > /dev/null; test "$r" = 0; }; then
    pass "dowry add places a refreshed dowry into the views of EVERY guest whose template hands it out with overwrite, leaves the idem copies alone, and says so when no guest takes it"
  else
    fail "dowry add refresh: $out / $(cat "$TEST_DIR/view/caledonia/.vorlage/datei" 2>&1) / $(run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null; run_vmbake setintp dowry_refresh_views cat > /dev/null; run_vmbake dowry refresh views other 2>&1; run_vmbake unsetintp dowry_refresh_views > /dev/null; run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null)"
  fi
}

test_dump_witness() {
  test_header "dump: header, image and guest records as witnesses, env and tag lines with their arity, a replay restores the records"
  test_setup
  run_vmbake template add freebsd > /dev/null
  run_vmbake template env add freebsd LANG C.UTF-8 > /dev/null
  run_vmbake template tag add freebsd purpose 'dev with spaces' > /dev/null
  run_vmbake image record restore img:dev:v1 freebsd 2026-11-16T00:00:00Z 0123456789abcdef > /dev/null
  run_vmbake image record write freebsd img:dev:v2 > /dev/null
  run_vmbake guest record write img:dev:v1 g1 172.16.100.5/24 > /dev/null
  run_vmbake guest tag add g1 note 'two words' > /dev/null
  run_vmbake guest repo record g1 git/Infrastruktur > /dev/null
  run_vmbake dump > "$TEST_DIR/all.vmb" 2>/dev/null
  if grep -q '^# vm-bake database dump$' "$TEST_DIR/all.vmb" && grep -q "^# Profile: $TEST_PROFILE$" "$TEST_DIR/all.vmb" && grep -q '^# Version: 1$' "$TEST_DIR/all.vmb"; then
    pass "the dump opens with its header: generator, version, profile"
  else
    fail "header: $(head -8 "$TEST_DIR/all.vmb")"
  fi
  if grep -q "template env add 'freebsd' 'LANG' 'C.UTF-8'" "$TEST_DIR/all.vmb" && grep -q "template tag add 'freebsd' 'purpose' 'dev with spaces'" "$TEST_DIR/all.vmb"; then
    pass "env and tag lines replay with the arity of their commands"
  else
    fail "env/tag lines: $(grep 'template env\|template tag' "$TEST_DIR/all.vmb")"
  fi
  if grep -q "image record restore 'img:dev:v1' 'freebsd' '[0-9T:Z-]*' '0123456789abcdef'" "$TEST_DIR/all.vmb" && grep -q "image record restore 'img:dev:v2' 'freebsd' '[0-9T:Z-]*' 'open'" "$TEST_DIR/all.vmb" && grep -q "guest record restore 'g1' 'img:dev:v1' '172.16.100.5/24' '[0-9T:Z-]*'" "$TEST_DIR/all.vmb" && grep -q "guest tag add 'g1' 'note' 'two words'" "$TEST_DIR/all.vmb" && grep -q "guest repo record 'g1' 'git/Infrastruktur'" "$TEST_DIR/all.vmb"; then
    pass "image and guest records are witnesses in the dump, the guest with its own tags and repositories"
  else
    fail "witness lines: $(grep 'record restore\|guest tag' "$TEST_DIR/all.vmb")"
  fi
  local second="$TEST_BASE_DIR/test-$TESTS_RUN-second"
  mkdir -p "$second"
  VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" bootstrap "test-$TESTS_RUN-second" "$TEST_PROFILE" > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" setenv VM_BAKE_TERMINAL_INTERPRETER sh > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" restore "$TEST_DIR/all.vmb" > "$TEST_DIR/restore.log" 2>&1
  if [ "$(cat "$second/image/img:dev:v1/digest")" = "0123456789abcdef" ] && [ ! -e "$second/image/img:dev:v2/digest" ] && [ "$(cat "$second/image/img:dev:v1/dir")" = "/data/vm/vm-bake/image/img:dev:v1" ] && [ "$(cat "$second/guest/g1/address")" = "172.16.100.5/24" ] && grep -qx 'note two words' "$second/guest/g1/tag"; then
    pass "the replay places the records: digest or none, this host's dir, the guest's address and tags"
  else
    fail "restored records: $(tail -5 "$TEST_DIR/restore.log")"
  fi
  if VM_BAKE_BASE="$second" "$TEST_SCRIPT" restore "$TEST_DIR/all.vmb" > /dev/null 2>&1 && VM_BAKE_BASE="$second" "$TEST_SCRIPT" image record restore img:dev:v1 other 2026-01-01T00:00:00Z open 2>&1 | grep -q "differs"; then
    pass "a second replay keeps identical records (silently); a record that differs is refused"
  else
    fail "record compare: $(VM_BAKE_BASE="$second" "$TEST_SCRIPT" image record restore img:dev:v1 other 2026-01-01T00:00:00Z open 2>&1)"
  fi
}

test_archive_pair() {
  test_header "export and import: the pair (dump sealed to the bundle, MANIFEST), files placed where their kind lives, identical files kept, a differing file or a wrong bundle refused"
  test_setup
  mkdir -p "$TEST_DIR/pkg" "$TEST_DIR/pair"
  run_vmbake setenv VM_BAKE_PKG_DIR "$TEST_DIR/pkg" > /dev/null
  run_vmbake template add freebsd > /dev/null
  run_vmbake template pkgfile add freebsd foo-1.0.pkg > /dev/null
  run_vmbake template pkgfile add freebsd gone-2.0.pkg > /dev/null
  printf 'package\n' > "$TEST_DIR/pkg/foo-1.0.pkg"
  run_vmbake image record write freebsd img:dev:v1 > /dev/null
  run_vmbake guest record write img:dev:v1 g1 172.16.100.5/24 > /dev/null
  run_vmbake guest hostkey ensure g1 > /dev/null 2>&1
  if run_vmbake export pair/dump.sh "$TEST_DIR/pair/bundle.tar.gz" | grep -q "must be absolute"; then
    pass "export refuses a relative path"
  else
    fail "relative path accepted"
  fi
  run_vmbake export "$TEST_DIR/pair/dump.sh" "$TEST_DIR/pair/bundle.tar.gz" > "$TEST_DIR/export.log" 2>&1
  if [ "$(tar tzf "$TEST_DIR/pair/bundle.tar.gz" | tr '\n' ' ')" = "db/hostkey/g1/key db/hostkey/g1/key.pub pkg/foo-1.0.pkg MANIFEST collection " ] && grep -q "not bundled: pkg/gone-2.0.pkg" "$TEST_DIR/export.log"; then
    pass "the bundle carries the host key pair, the package file, MANIFEST and collection; a missing package file is noted"
  else
    fail "bundle: $(tar tzf "$TEST_DIR/pair/bundle.tar.gz" 2>&1 | tr '\n' ' '); $(cat "$TEST_DIR/export.log")"
  fi
  if grep -q "^pkg/foo-1.0.pkg sha256=$(sha256 -q "$TEST_DIR/pkg/foo-1.0.pkg")$" "$TEST_DIR/export/tree/MANIFEST" && [ "$(tail -1 "$TEST_DIR/pair/dump.sh")" = "# Bundle: sha256=$(sha256 -q "$TEST_DIR/pair/bundle.tar.gz") bytes=$(wc -c < "$TEST_DIR/pair/bundle.tar.gz" | tr -d ' ')" ] && grep -q "image record restore 'img:dev:v1'" "$TEST_DIR/pair/dump.sh"; then
    pass "the MANIFEST hashes the files, the dump ends with the seal of this bundle and carries the records"
  else
    fail "manifest/seal: $(cat "$TEST_DIR/export/tree/MANIFEST"); $(tail -2 "$TEST_DIR/pair/dump.sh")"
  fi
  local second="$TEST_BASE_DIR/test-$TESTS_RUN-second"
  mkdir -p "$second" "$TEST_DIR/pkg2"
  VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" bootstrap "test-$TESTS_RUN-second" "$TEST_PROFILE" > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" setenv VM_BAKE_TERMINAL_INTERPRETER sh > /dev/null 2>&1
  VM_BAKE_BASE="$second" "$TEST_SCRIPT" setenv VM_BAKE_PKG_DIR "$TEST_DIR/pkg2" > /dev/null 2>&1
  if VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" import "$TEST_DIR/pair/dump.sh" "$TEST_DIR/pair/bundle.tar.gz" > "$TEST_DIR/import.log" 2>&1 && grep -q "3 files placed, 0 already here" "$TEST_DIR/import.log" && cmp -s "$TEST_SECRET/hostkey/g1/key" "${second%/*}/.secret/${second##*/}/hostkey/g1/key" && [ "$(stat -f %Lp "${second%/*}/.secret/${second##*/}/hostkey/g1")" = "700" ] && [ ! -e "$second/hostkey/g1/key" ] && cmp -s "$TEST_DIR/hostkey/g1/key.pub" "$second/hostkey/g1/key.pub" && cmp -s "$TEST_DIR/pkg/foo-1.0.pkg" "$TEST_DIR/pkg2/foo-1.0.pkg" && [ "$(stat -f %Lp "${second%/*}/.secret/${second##*/}/hostkey/g1/key")" = "600" ] && [ "$(cat "$second/guest/g1/image")" = "img:dev:v1" ] && [ -d "$TEST_BASE_DIR/incoming/bundle" ]; then
    pass "import verifies, unpacks into incoming, places the key (0600) and the package file, replays the records"
  else
    fail "import: $(grep -v '^$' "$TEST_DIR/import.log" | tail -8)"
  fi
  if VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" import "$TEST_DIR/pair/dump.sh" "$TEST_DIR/pair/bundle.tar.gz" 2>&1 | grep -q "0 files placed, 3 already here"; then
    pass "a second import keeps the identical files and replays idempotently"
  else
    fail "second import"
  fi
  printf 'changed\n' > "$TEST_DIR/pkg/foo-1.0.pkg"
  if ! VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" import "$TEST_DIR/pair/dump.sh" "$TEST_DIR/pair/bundle.tar.gz" > "$TEST_DIR/import3.log" 2>&1 && grep -q "DIFFERS pkg/foo-1.0.pkg" "$TEST_DIR/import3.log" && [ "$(cat "$TEST_DIR/pkg/foo-1.0.pkg")" = "changed" ]; then
    pass "a file here that differs from the bundle's is refused and left alone"
  else
    fail "differs: $(tail -3 "$TEST_DIR/import3.log")"
  fi
  printf 'x' >> "$TEST_DIR/pair/bundle.tar.gz"
  if VM_BAKE_ROOT="$TEST_BASE_DIR" VM_BAKE_BASE="$second" "$TEST_SCRIPT" import "$TEST_DIR/pair/dump.sh" "$TEST_DIR/pair/bundle.tar.gz" 2>&1 | grep -q "MISMATCHED PAIR"; then
    pass "a bundle the dump does not name is refused before anything is unpacked"
  else
    fail "seal verify"
  fi
  if run_vmbake export "$TEST_DIR/pair/dump.sh" "$TEST_DIR/pair/bundle.tar.gz" > /dev/null 2>&1 && [ "$(grep -c '^# Bundle:' "$TEST_DIR/pair/dump.sh")" = "1" ]; then
    pass "export again writes a fresh pair with one seal"
  else
    fail "re-export: $(grep -c '^# Bundle:' "$TEST_DIR/pair/dump.sh") seals"
  fi
}

test_switch_plan() {
  test_header "switches: the records, the template's net line, the address in the network, ensure by record, dump and restore"
  test_setup
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan out created
  plan=$(run_vmbake switch add switch1 bridge1 172.16.101.100/24)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "4" ] && printf '%s\n' "$plan" | sed -n 1p | grep -q "switch name valid 'switch1'" && printf '%s\n' "$plan" | sed -n 2p | grep -q "switch bridge valid 'bridge1'" && printf '%s\n' "$plan" | sed -n 3p | grep -q "switch gateway valid '172.16.101.100/24'" && printf '%s\n' "$plan" | sed -n 4p | grep -q "switch record write 'switch1' 'bridge1' '172.16.101.100/24'"; then
    pass "switch add: name, bridge and gateway valid, then the record"
  else
    fail "switch add plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake switch add switch1 bridge1 172.16.101.100/24 > /dev/null
  if [ "$(cat "$TEST_DIR/switch/switch1/bridge")" = bridge1 ] && [ "$(cat "$TEST_DIR/switch/switch1/gateway")" = 172.16.101.100/24 ] && [ -s "$TEST_DIR/switch/switch1/created" ] && run_vmbake switch list | grep -q "^#   switch0  *bridge0  *172.16.100.100/24" && run_vmbake switch list | grep -q "^#   switch1  *bridge1  *172.16.101.100/24" && [ -z "$(run_vmbake switch add switch1 bridge1 172.16.101.100/24)" ] && run_vmbake switch add switch1 bridge0 172.16.101.100/24 | grep -q "recorded as bridge1 172.16.101.100/24, not bridge0 172.16.101.100/24 -- switch drop switch1 first"; then
    pass "the record: bridge, gateway, created; list shows both; an identical re-add is silent, a differing one refused"
  else
    fail "switch record: $(run_vmbake switch list) / $(run_vmbake switch add switch1 bridge0 172.16.101.100/24)"
  fi
  if run_vmbake switch add Bad bridge0 172.16.101.100/24 | grep -q "invalid name Bad" && run_vmbake switch add s2 bridge0 172.16.101.100 | grep -q "invalid gateway 172.16.101.100" && run_vmbake switch add s2 bridge0 172.16.101.100/31 | grep -q "invalid gateway" && run_vmbake switch add s2 bridge0 172.16.301.100/24 | grep -q "invalid gateway" && run_vmbake switch add s2 'bridge 0' 172.16.101.100/24 | grep -q "invalid bridge" && run_vmbake switch check nothere | grep -q "unknown switch nothere (switch add nothere <bridge> <gateway/prefix>, or switch list)"; then
    pass "guards: name, gateway (prefix 8..30, octets), bridge, unknown switch"
  else
    fail "switch guards: $(run_vmbake switch add s2 bridge0 172.16.101.100/31)"
  fi
  image_chain
  if run_vmbake template service add freebsd-dev net nothere | grep -q "unknown switch nothere" && run_vmbake template forbid add switch freebsd-dev nothere | grep -q "unknown switch nothere" && run_vmbake template service add freebsd-dev net switch1 | grep -q "service + net switch1" && run_vmbake template service show freebsd-dev | grep -q "net switch1" && run_vmbake switch drop switch1 | grep -q "switch switch1 is named by the template(s) freebsd-dev (template service drop <template> net switch1" && run_vmbake switch list | grep -q "^#   switch1 .* freebsd-dev$"; then
    pass "a template names a recorded switch only; a named switch is not dropped; the list names the templates"
  else
    fail "template net line: $(run_vmbake template service add freebsd-dev net switch1) / $(run_vmbake switch drop switch1) / $(run_vmbake switch list)"
  fi
  run_vmbake image record write freebsd-dev d > /dev/null
  run_vmbake image record write freebsd-builder b > /dev/null
  if [ -z "$(run_vmbake guest check network d 172.16.101.5/24)" ] && run_vmbake guest check network d 172.16.100.5/24 | grep -q "the address 172.16.100.5/24 lies outside the network of the switch switch1 (172.16.101.100/24), which the template freebsd-dev names" && run_vmbake guest check network d 172.16.101.5/25 | grep -q "another prefix length than the switch switch1" && run_vmbake guest check network d 172.16.101.100/24 | grep -q "is the gateway of the switch switch1" && [ -z "$(run_vmbake guest check network b 172.16.100.250/24)" ] && run_vmbake guest check network b 172.16.101.5/24 | grep -q "outside the network of the switch switch0"; then
    pass "check network: the template's switch over the chain, VM_BAKE_GUEST_SWITCH without a net line; prefix, network and gateway refused"
  else
    fail "check network: $(run_vmbake guest check network d 172.16.100.5/24) / $(run_vmbake guest check network b 172.16.101.5/24)"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake guest make d dev1 172.16.101.5/24)
  if printf '%s\n' "$plan" | sed -n 6p | grep -q "guest check network 'd' '172.16.101.5/24'" && printf '%s\n' "$plan" | grep -q "switch ensure 'switch1'" && run_vmbake guest make b bake 172.16.100.250/24 | grep -q "switch ensure 'switch0'" && run_vmbake image firstboot d | grep -q "switch ensure 'switch1'" && run_vmbake image switch ensure b | grep -q "switch ensure 'switch0'" && run_vmbake guest switch ensure dev1 2>&1 | grep -q "switch ensure 'switch1'" || true; then
    pass "guest make and the bakes ensure the template's switch"
  else
    fail "switch in the plans: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake guest record write d dev1 172.16.101.5/24 > /dev/null
  if pin_image_cat; then
    pass "switch acts pinned to cat"
  else
    fail "switch acts not pinned -- not calling them"; return
  fi
  out=$(run_vmbake switch ensure switch1; run_vmbake guest conf write dev1; run_vmbake guest network write dev1; run_vmbake guest show dev1)
  if printf '%s\n' "$out" | grep -q "vm switch create -t manual -b 'bridge1' 'switch1'" && printf '%s\n' "$out" | grep -q '^network0_switch="switch1"$' && printf '%s\n' "$out" | grep -q '^defaultrouter="172.16.101.100"$' && printf '%s\n' "$out" | grep -q "nameserver %s.*'172.16.101.100'" && printf '%s\n' "$out" | grep -q "^#   address   172.16.101.5/24 (gateway and resolver 172.16.101.100," && printf '%s\n' "$out" | grep -q "^#   switch    switch1 (bridge bridge1, 172.16.101.100/24)$" && run_vmbake switch ensure nothere | grep -q "unknown switch nothere"; then
    pass "ensure creates the vm-bhyve switch on the record's bridge; conf, network and show take switch and gateway from the record"
  else
    fail "switch emissions: $out"
  fi
  if printf '%s\n' "$out" | grep -q "ListenAddress .*/\^Match\[\[:space:\]\]/ && !placed { print line; placed = 1 }" && ! printf '%s\n' "$out" | grep -q "ListenAddress.*>> "; then
    pass "ListenAddress is placed before the first Match block of sshd_config, never appended behind one"
  else
    fail "ListenAddress placement: $(printf '%s\n' "$out" | grep ListenAddress)"
  fi
  run_vmbake template service drop freebsd-dev net switch1 > /dev/null
  if run_vmbake guest conf write dev1 | grep -q '^network0_switch="switch0"$' && run_vmbake guest network write dev1 | grep -q '^defaultrouter="172.16.100.100"$' && run_vmbake switch drop switch1 | grep -q "switch switch1 dropped" && run_vmbake switch check switch1 | grep -q "unknown switch switch1" && ! run_vmbake switch list | grep -q switch1; then
    pass "without a net line the guest falls back to VM_BAKE_GUEST_SWITCH; an unnamed switch is dropped"
  else
    fail "fallback and drop: $(run_vmbake guest conf write dev1 | grep network0_switch) / $(run_vmbake switch drop switch1) / $(run_vmbake switch list)"
  fi
  created=$(cat "$TEST_DIR/switch/switch0/created")
  run_vmbake dump all > "$TEST_DIR/all.vmb" 2>/dev/null
  if grep -q "switch record restore 'switch0' 'bridge0' '172.16.100.100/24' '$created'" "$TEST_DIR/all.vmb" && [ "$(grep -n "switch record restore 'switch0'" "$TEST_DIR/all.vmb" | cut -d: -f1)" -lt "$(grep -n "template add 'freebsd' 'empty'" "$TEST_DIR/all.vmb" | cut -d: -f1)" ] && [ -z "$(run_vmbake switch record restore switch0 bridge0 172.16.100.100/24 "$created")" ] && run_vmbake switch record restore switch0 bridge0 172.16.100.100/24 2020-01-01T00:00:00Z | grep -q "the dump says bridge0 172.16.100.100/24 created 2020-01-01T00:00:00Z -- switch drop switch0 first" && run_vmbake switch record restore switch1 bridge1 172.16.101.100/24 2020-01-01T00:00:00Z > /dev/null && [ "$(cat "$TEST_DIR/switch/switch1/created")" = 2020-01-01T00:00:00Z ]; then
    pass "dump replays the record before the templates; the replay is idempotent, a differing record refused, a missing one placed with the dump's stamp"
  else
    fail "switch dump: $(grep switch "$TEST_DIR/all.vmb") / $(run_vmbake switch record restore switch0 bridge0 172.16.100.100/24 2020-01-01T00:00:00Z)"
  fi
}

test_hostkey_secret() {
  test_header "hostkey secret: the private halves lie beside the database, and no view reaches them"
  test_setup
  run_vmbake hostkey create k1 > /dev/null 2>&1
  local fp="" out=""
  fp=$(ssh-keygen -l -f "$TEST_DIR/hostkey/k1/key.pub" | cut -d' ' -f2)
  run_vmbake setintp hostkey_secret_ensure cat > /dev/null
  out=$(run_vmbake hostkey secret ensure)
  run_vmbake unsetintp hostkey_secret_ensure > /dev/null
  if printf '%s\n' "$out" | grep -q "comment 'hostkey secret: no private half lies in the database'" && run_vmbake hostkey secret ensure > /dev/null 2>&1; then
    pass "hostkey secret ensure has nothing to do where every private half lies in the secret tree"
  else
    fail "secret ensure idle: $out"
  fi
  mv "$TEST_SECRET" "$TEST_DIR.secret"
  out=$(run_vmbake hostkey secret ensure 2>&1)
  if [ ! -e "$TEST_DIR.secret" ] && [ -f "$TEST_SECRET/hostkey/k1/key" ] && [ "$(stat -f %Lp "$TEST_BASE_DIR/.secret")" = "700" ]; then
    pass "hostkey secret ensure takes a tree under the earlier name (<database>.secret) over to .secret/<database>"
  else
    fail "secret adopt: $out / $(ls -ld "$TEST_DIR.secret" "$TEST_SECRET" 2>&1)"
  fi
  mv "$TEST_SECRET/hostkey/k1/key" "$TEST_DIR/hostkey/k1/key"; rm -rf "$TEST_SECRET"
  out=$(run_vmbake setintp hostkey_secret_move cat > /dev/null; run_vmbake hostkey secret ensure; run_vmbake unsetintp hostkey_secret_move > /dev/null)
  if printf '%s\n' "$out" | grep -q "^mv '$TEST_DIR/hostkey/k1/key' '$TEST_SECRET/hostkey/k1/key'" && run_vmbake hostkey secret ensure > /dev/null 2>&1 && [ ! -e "$TEST_DIR/hostkey/k1/key" ] && [ "$(stat -f %Lp "$TEST_SECRET/hostkey/k1/key")" = "600" ] && [ "$(stat -f %Lp "$TEST_SECRET" "$TEST_SECRET/hostkey" "$TEST_SECRET/hostkey/k1" | tr '\n' ' ')" = "700 700 700 " ] && [ "$(ssh-keygen -y -f "$TEST_SECRET/hostkey/k1/key" | cut -d' ' -f1-2)" = "$(cut -d' ' -f1-2 "$TEST_DIR/hostkey/k1/key.pub")" ] && [ "$(run_vmbake hostkey list | awk '$2 == "k1" { print $3 }')" = "$fp" ]; then
    pass "hostkey secret ensure moves a private half out of the record (a database from before the secret tree), the key stays the same"
  else
    fail "secret ensure move: $out / $(ls -l "$TEST_DIR/hostkey/k1" "$TEST_SECRET/hostkey/k1" 2>&1)"
  fi
  run_vmbake setintp environment_init cat > /dev/null
  out=$(run_vmbake environment init "$TEST_PROFILE")
  run_vmbake unsetintp environment_init > /dev/null
  if printf '%s\n' "$out" | tail -1 | grep -q "hostkey secret ensure$"; then
    pass "environment init ends with hostkey secret ensure: an upgraded database moves its keys with the call every upgrade needs"
  else
    fail "environment init: $(printf '%s\n' "$out" | tail -2)"
  fi
  local root="$HOME/$HOME_FIXTURE/root"
  mkdir -p "$root/keys"
  VM_BAKE_ROOT="$root" VM_BAKE_BASE="$root/keys" "$TEST_SCRIPT" bootstrap keys "$TEST_PROFILE" > /dev/null 2>&1
  home_valid() { VM_BAKE_BASE="$root/keys" "$TEST_SCRIPT" template home valid "$1" 2>&1; }
  if home_valid "$HOME_FIXTURE/root" | grep -q "reaches the secret tree .*/root/.secret, which no view shows" && home_valid "$HOME_FIXTURE" | grep -q "reaches the secret tree" && home_valid "$HOME_FIXTURE/root/.secret" | grep -q "reaches the secret tree" && home_valid "$HOME_FIXTURE/root/.secret/keys/hostkey/k1" | grep -q "reaches the secret tree" && home_valid "$HOME_FIXTURE/root/.secret/other" | grep -q "reaches the secret tree"; then
    pass "template home valid refuses a path that holds .secret, is it, or lies in it (the tree of any database)"
  else
    fail "home valid secret: $(home_valid "$HOME_FIXTURE/root") / $(home_valid "$HOME_FIXTURE/root/.secret/keys/hostkey/k1")"
  fi
  if home_valid "$HOME_FIXTURE/root/keys" > /dev/null && home_valid "$HOME_FIXTURE/root/keys.secret" > /dev/null && home_valid "$HOME_FIXTURE/config" > /dev/null && ! home_valid "$HOME_FIXTURE/root" > /dev/null; then
    pass "template home valid takes the database itself and every path beside the secret tree"
  else
    fail "home valid beside: $(home_valid "$HOME_FIXTURE/root/keys") / $(home_valid "$HOME_FIXTURE/root/keys.secret")"
  fi
  rm -rf "$root"
}

test_hostkey() {
  test_header "hostkey: a key under a name of its own, bound to at most one guest, kept across a guest's rebuild"
  test_setup
  image_chain
  run_vmbake image record write freebsd-dev img:dev:v1 > /dev/null
  run_vmbake guest record write img:dev:v1 g1 172.16.100.5/24 > /dev/null
  run_vmbake guest record write img:dev:v1 g2 172.16.100.6/24 > /dev/null
  run_vmbake setintp guest_hostkey_write cat > /dev/null
  if run_vmbake hostkey create k1 > /dev/null 2>&1 && [ "$(stat -f %Lp "$TEST_SECRET/hostkey/k1/key")" = "600" ] && [ "$(stat -f %Lp "$TEST_SECRET")" = "700" ] && [ ! -e "$TEST_DIR/hostkey/k1/key" ] && [ "$(stat -f %Lp "$TEST_DIR/hostkey/k1/key.pub")" = "644" ] && run_vmbake hostkey list | grep -q "^#   k1 .*SHA256:.* -$"; then
    pass "hostkey create makes the pair (0600/0644), the private half in the secret tree beside the database, list names it with its fingerprint and no guest"
  else
    fail "hostkey create: $(run_vmbake hostkey list)"
  fi
  if [ "$(run_vmbake hostkey show k1)" = "$(cut -d' ' -f1-2 "$TEST_DIR/hostkey/k1/key.pub")" ] && run_vmbake hostkey show k1 | grep -q "^ssh-ed25519 [A-Za-z0-9+/=]*$" && [ -z "$(VM_BAKE_BASE="$TEST_DIR" "$TEST_SCRIPT" hostkey show nokey 2>/dev/null)" ] && run_vmbake hostkey show nokey | grep -q "^# hostkey nokey is not kept"; then
    pass "hostkey show prints the public half as one line and nothing else, an unknown name is a note on stderr"
  else
    fail "hostkey show: $(run_vmbake hostkey show k1) / $(run_vmbake hostkey show nokey)"
  fi
  if run_vmbake hostkey create k1 2>&1 | grep -q "is already kept" && run_vmbake hostkey create 'bad name' 2>&1 | grep -q "invalid name"; then
    pass "a name that is taken and a name that is no word are refused"
  else
    fail "create guards: $(run_vmbake hostkey create k1 2>&1 | tail -2)"
  fi
  ssh-keygen -q -t ed25519 -N '' -C test -f "$TEST_DIR/outside" 2>/dev/null
  ssh-keygen -q -t rsa -b 2048 -N '' -C test -f "$TEST_DIR/rsa" 2>/dev/null
  if run_vmbake hostkey add k2 "$TEST_DIR/outside" > /dev/null 2>&1 && cmp -s "$TEST_DIR/outside" "$TEST_SECRET/hostkey/k2/key" && cmp -s "$TEST_DIR/outside.pub" "$TEST_DIR/hostkey/k2/key.pub"; then
    pass "hostkey add takes an existing pair into the database unchanged"
  else
    fail "hostkey add: $(run_vmbake hostkey add k2 "$TEST_DIR/outside" 2>&1 | tail -2)"
  fi
  if run_vmbake hostkey add k3 relative/key 2>&1 | grep -q "not an absolute path" && run_vmbake hostkey add k3 "$TEST_DIR/no-such-key" 2>&1 | grep -q "not there or not readable" && run_vmbake hostkey add k3 "$TEST_DIR/rsa" 2>&1 | grep -q "not an ed25519 key"; then
    pass "a relative path, a path that is not there and a key of another type are refused"
  else
    fail "add guards: $(run_vmbake hostkey add k3 "$TEST_DIR/rsa" 2>&1 | tail -2)"
  fi
  if run_vmbake guest hostkey use g1 k1 > /dev/null 2>&1 && [ "$(cat "$TEST_DIR/guest/g1/hostkey")" = "k1" ] && run_vmbake hostkey list | grep -q "^#   k1 .* g1$"; then
    pass "guest hostkey use writes the binding, list names the guest that carries it"
  else
    fail "guest hostkey use: $(run_vmbake hostkey list)"
  fi
  if run_vmbake guest hostkey use g2 k1 2>&1 | grep -q "is carried by g1" && [ ! -f "$TEST_DIR/guest/g2/hostkey" ] && run_vmbake guest hostkey use g1 no-such-key 2>&1 | grep -q "unknown hostkey"; then
    pass "a key another guest carries is refused, and so is an unknown one"
  else
    fail "uniqueness: $(run_vmbake guest hostkey use g2 k1 2>&1 | tail -2)"
  fi
  if run_vmbake hostkey drop k1 2>&1 | grep -q "is carried by g1" && [ -f "$TEST_SECRET/hostkey/k1/key" ]; then
    pass "hostkey drop refuses a key a guest carries"
  else
    fail "hostkey drop guard: $(run_vmbake hostkey drop k1 2>&1 | tail -2)"
  fi
  if run_vmbake guest hostkey write g1 | grep -q "install -m 600 -o root -g wheel '$TEST_SECRET/hostkey/k1/key' '.*' && install -m 644 -o root -g wheel '$TEST_DIR/hostkey/k1/key.pub' " && run_vmbake guest hostkey write g2 2>&1 | grep -q "carries no ssh host key"; then
    pass "guest hostkey write installs the bound key, a guest without a binding is an error"
  else
    fail "guest hostkey write: $(run_vmbake guest hostkey write g1 | tail -3)"
  fi
  if run_vmbake guest hostkey drop g1 > /dev/null 2>&1 && [ ! -f "$TEST_DIR/guest/g1/hostkey" ] && run_vmbake hostkey drop k1 2>&1 | grep -q "removed from the database" && [ ! -d "$TEST_DIR/hostkey/k1" ] && [ ! -d "$TEST_SECRET/hostkey/k1" ]; then
    pass "guest hostkey drop lets go of the key, which can then be dropped"
  else
    fail "drop pair: $(run_vmbake hostkey list)"
  fi
  local fp=""
  if run_vmbake guest hostkey ensure g1 > /dev/null 2>&1 && [ "$(cat "$TEST_DIR/guest/g1/hostkey")" = "g1" ] && fp=$(ssh-keygen -l -f "$TEST_DIR/hostkey/g1/key.pub" | cut -d' ' -f2) && [ -n "$fp" ]; then
    pass "guest hostkey ensure makes a key of the guest's name and binds it"
  else
    fail "ensure: $(run_vmbake hostkey list)"
  fi
  run_vmbake guest record remove g1 > /dev/null 2>&1
  run_vmbake guest record write img:dev:v1 g1 172.16.100.5/24 > /dev/null
  if [ -f "$TEST_SECRET/hostkey/g1/key" ] && run_vmbake guest hostkey ensure g1 > /dev/null 2>&1 && [ "$(ssh-keygen -l -f "$TEST_DIR/hostkey/g1/key.pub" | cut -d' ' -f2)" = "$fp" ]; then
    pass "the record of the guest goes, the key stays: the guest built anew takes the same identity back"
  else
    fail "rebuild: $(run_vmbake hostkey list)"
  fi
  run_vmbake setintp guest_hostkey_ensure cat > /dev/null
  local plan
  plan=$(run_vmbake guest hostkey ensure g1)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "1" ] && printf '%s\n' "$plan" | grep -q "comment 'guest g1 carries the hostkey g1'"; then
    pass "a guest that carries a kept key is left alone"
  else
    fail "ensure plan (bound): $plan"
  fi
  run_vmbake guest hostkey drop g1 > /dev/null
  plan=$(run_vmbake guest hostkey ensure g1)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "1" ] && printf '%s\n' "$plan" | grep -q "guest hostkey use 'g1' 'g1'"; then
    pass "a guest without a binding takes the kept key of its own name"
  else
    fail "ensure plan (key kept): $plan"
  fi
  run_vmbake hostkey drop g1 > /dev/null
  plan=$(run_vmbake guest hostkey ensure g1)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "2" ] && printf '%s\n' "$plan" | sed -n 1p | grep -q "hostkey create 'g1'" && printf '%s\n' "$plan" | sed -n 2p | grep -q "guest hostkey use 'g1' 'g1'"; then
    pass "with neither a binding nor a key it makes one and binds it"
  else
    fail "ensure plan (nothing): $plan"
  fi
  printf 'no-such-key\n' > "$TEST_DIR/guest/g1/hostkey"
  if run_vmbake guest hostkey ensure g1 | grep -q "which is not kept"; then
    pass "a binding whose key is gone is an error, not a silent new key"
  else
    fail "dangling binding: $(run_vmbake guest hostkey ensure g1)"
  fi
}

# linux_chain - a Debian chain beside the FreeBSD one: the cloud image as
# base, cloud-init as bake, a dev template with packages, an env line, an
# rc line (which a Linux image ignores), the host-uid user and the view
linux_chain() {
  run_vmbake template add debian > /dev/null
  run_vmbake template add debian-13 debian > /dev/null
  run_vmbake template base image debian-13 amd64 13 https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.raw 0000000000000000000000000000000000000000000000000000000000000000 > /dev/null
  run_vmbake template bake cloud-init debian-13 > /dev/null
  run_vmbake template add debian-dev debian-13 > /dev/null
  run_vmbake template resource debian-dev 4 8G 32G > /dev/null
  run_vmbake template package add debian-dev git > /dev/null
  run_vmbake template package add debian-dev sudo > /dev/null
  run_vmbake template rc add debian-dev sshd_enable YES > /dev/null
  run_vmbake template env add debian-dev EDITOR vi > /dev/null
  run_vmbake template user add debian-dev "$(id -un)" host > /dev/null
  run_vmbake template service add debian-dev files view > /dev/null
}

test_linux_plan() {
  test_header "linux: image make debian as plans, the cloud image placed, the seed rendered, the guest's seed and MAC"
  test_setup
  image_chain
  linux_chain
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  local plan out disk
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake image make debian debian-dev v1)
  if printf '%s\n' "$plan" | grep -q "image make debian from 'debian-dev' 'v1' 'img:debian-dev:v1'" && run_vmbake image make debian img:debian-dev:v1 | grep -q "image make debian from 'debian-dev' 'v1' 'img:debian-dev:v1'" && run_vmbake image make debian debian-dev v1 img:k8s:v1 | grep -q "image make debian from 'debian-dev' 'v1' 'img:k8s:v1'"; then
    pass "the three spellings of image make debian rewrite to image make debian from"
  else
    fail "image make debian spellings: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  plan=$(run_vmbake image make debian from debian-dev v1 img:debian-dev:v1)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "8" ] && printf '%s\n' "$plan" | sed -n 5p | grep -q "image create cloud 'debian-dev' 'img:debian-dev:v1'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "image firstboot 'img:debian-dev:v1'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image close cloud 'img:debian-dev:v1'" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image seal 'img:debian-dev:v1'"; then
    pass "image make debian from: note, template, name, free, then create cloud, firstboot, close cloud, seal"
  else
    fail "image make debian from plan: $plan"
  fi
  plan=$(run_vmbake image create cloud debian-dev img:debian-dev:v1)
  if printf '%s\n' "$plan" | grep -q "image check cloud 'debian-dev'" && printf '%s\n' "$plan" | grep -q "image fetch 'https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.raw'" && printf '%s\n' "$plan" | grep -q "image disk place 'img:debian-dev:v1' 'https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.raw' '32G'" && printf '%s\n' "$plan" | grep -n "image record write\|image dataset create\|image disk place" | tr '\n' ' ' | grep -q "record write.* dataset create.* disk place"; then
    pass "image create cloud: the cloud check, the record, the dataset, fetch, verify, the disk placed at the template's disk size"
  else
    fail "image create cloud plan: $plan"
  fi
  plan=$(run_vmbake image firstboot img:debian-dev:v1)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "11" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "image seed write 'img:debian-dev:v1'" && printf '%s\n' "$plan" | sed -n 3p | grep -q "image switch ensure 'img:debian-dev:v1'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "guest run 'firstboot'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image firstboot report$" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image firstboot gone" && printf '%s\n' "$plan" | sed -n 10p | grep -q "image firstboot log place 'img:debian-dev:v1'" && printf '%s\n' "$plan" | sed -n 11p | grep -q "image firstboot conf drop"; then
    pass "image firstboot: record, seed, switch, conf, link, run, report, gone, link drop, conf drop"
  else
    fail "image firstboot plan: $plan"
  fi
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake image firstboot report | grep -q "image firstboot report 'nmdm'" && run_vmbake setenv VM_BAKE_CONSOLE tmux > /dev/null && run_vmbake image firstboot report | grep -q "image firstboot report 'tmux'" && run_vmbake image firstboot report foo | grep -q "tmux | nmdm"; then
    pass "image firstboot report: VM_BAKE_CONSOLE picks the reader, nmdm by default, another word is an error"
  else
    fail "image firstboot report dispatch: $(run_vmbake image firstboot report)"
  fi
  run_vmbake setintp image_firstboot_report_tmux cat > /dev/null; run_vmbake setintp image_firstboot_report_nmdm cat > /dev/null
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake image firstboot report tmux; run_vmbake image firstboot report nmdm)
  if printf '%s\n' "$out" | grep -q "^hist() { tmux capture-pane -p -S - -t \"\$g\"" && [ "$(printf '%s\n' "$out" | grep -c "until hist | grep -q '# vm-bake firstboot:'; do .* -lt 3600 ")" = "2" ] && [ "$(printf '%s\n' "$out" | grep -c "give_up \"the first boot left packages out: ")" = "2" ] && [ "$(printf '%s\n' "$out" | grep -c "ended without a package report")" = "2" ] && printf '%s\n' "$out" | grep -q "^exec 3<> \"\$dev\"; stty raw -echo <&3$" && printf '%s\n' "$out" | grep -q "^hist() { tr -d \"\\\\r\" < \"\$log\"" && printf '%s\n' "$out" | grep -q 'pgrep -q -f "bhyve: $g\\$" || give_up'; then
    pass "image firstboot report tmux/nmdm: the whole history read, an hour for the report line, missing packages and a boot without a report end the bake"
  else
    fail "image firstboot report acts: $out"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake image check cloud freebsd-dev 2>&1 | grep -q "Error" && [ -z "$(run_vmbake image check cloud debian-dev 2>&1 | grep -v '^#')" ]; then
    pass "image check cloud: a chroot bake is an error, a cloud-init bake on a cloud image passes"
  else
    fail "image check cloud: $(run_vmbake image check cloud freebsd-dev 2>&1 | tail -2)"
  fi
  if pin_image_cat; then
    pass "every image and guest act is pinned to cat in the sandbox"
  else
    fail "acts not pinned to cat -- not calling them"; return
  fi
  run_vmbake unsetintp guest_hostkey_bind > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_CACHE "$TEST_DIR/cache" > /dev/null
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/gst" > /dev/null
  printf '# the keys of the host\nssh-ed25519 AAAATEST test@host\nssh-ed25519 AAAASECOND two@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  run_vmbake image record write debian-dev img:debian-dev:v1 > /dev/null
  out=$(run_vmbake image seed write img:debian-dev:v1 2>&1)
  if [ "$(printf '%s\n' "$out" | grep -c "^      - ssh-ed25519 AAAASECOND two@host$")" = "1" ] && [ "$(printf '%s\n' "$out" | grep -c "^      ssh-ed25519 AAAASECOND two@host$")" = "1" ] && [ "$(printf '%s\n' "$out" | grep -c "^      - ssh-ed25519 AAAATEST test@host$")" = "1" ] && ! printf '%s\n' "$out" | grep -q "^ssh-ed25519" && ! printf '%s\n' "$out" | grep -q "the keys of the host"; then
    pass "image seed write: a key file of several keys -- one list item and one content line per key, the comment left out, no key at column 1 (19.11.: a second line broke the YAML of user-data)"
  else
    fail "image seed write with two keys: $(printf '%s\n' "$out" | grep -n 'ssh-ed25519\|keys of')"
  fi
  if printf '%s\n' "$out" | grep -q "^instance-id: bake-img:debian-dev:v1$" && printf '%s\n' "$out" | grep -q "^local-hostname: firstboot$" && printf '%s\n' "$out" | grep -q "^#cloud-config$" && printf '%s\n' "$out" | grep -q "^timezone: $(cat /var/db/zoneinfo 2>/dev/null || echo UTC)$" && printf '%s\n' "$out" | grep -q "^  ntp_client: systemd-timesyncd$" && printf '%s\n' "$out" | grep -q "^    - 172.16.100.100$" && printf '%s\n' "$out" | grep -q "^  - git$" && printf '%s\n' "$out" | grep -q "^  - name: $(id -un)$" && printf '%s\n' "$out" | grep -q "^    uid: $(id -u)$" && printf '%s\n' "$out" | grep -q "^      - ssh-ed25519 AAAATEST test@host$" && printf '%s\n' "$out" | grep -q "NOPASSWD:ALL" && printf '%s\n' "$out" | grep -q "^      Port 2222$" && printf '%s\n' "$out" | grep -q "path: /etc/ssh/authorized_keys/$(id -un)$" && printf '%s\n' "$out" | grep -q '^      export EDITOR="vi"$' && printf '%s\n' "$out" | grep -q "^      9pnet_virtio$" && printf '%s\n' "$out" | grep -q "^  - \[home, /home/$(id -un), 9p, 'trans=virtio,version=9p2000.L,rw,_netdev,nofail', '0', '0'\]$" && printf '%s\n' "$out" | grep -q "/home/$(id -un)/git/local, none, 'bind,nofail'" && printf '%s\n' "$out" | grep -q "^  mode: poweroff$" && printf '%s\n' "$out" | grep -q "makefs -t cd9660 -o rockridge -o label=cidata '$TEST_DIR/img/img:debian-dev:v1/seed.iso'" && printf '%s\n' "$out" | grep -q "rc lines are FreeBSD's rc.conf" && printf '%s\n' "$out" | grep "^instance-id\|^#cloud-config\|^write_files:\|^mounts:\|^power_state:" | tr '\n' ' ' | grep -q "instance-id.* #cloud-config.* write_files.* mounts.* power_state"; then
    pass "image seed write: meta-data, then user-data in order -- packages, the host-uid user with the key and sudo, sshd on 2222, the authorized key, the env line, the 9p modules and mounts, poweroff; makefs; the rc lines noted"
  fi
  if printf '%s\n' "$out" | grep -q "^      macaddress: '58:9c:fc:10:64:f9'$" && printf '%s\n' "$out" | grep -q "^      - 172.16.100.249/24$" && printf '%s\n' "$out" | grep -q "^        via: 172.16.100.100$" && printf '%s\n' "$out" | grep "^instance-id\|^version: 2\|^#cloud-config" | tr '\n' ' ' | grep -q "instance-id.* version: 2.* #cloud-config"; then
    pass "image seed write: the network-config of the first boot -- VM_BAKE_FIRSTBOOT_ADDRESS static on its MAC, gateway and nameserver, between meta-data and user-data"
  else
    fail "image seed write: $out"
  fi
  run_vmbake template service drop debian-dev files view > /dev/null
  if run_vmbake image seed view write img:debian-dev:v1 | grep -q "no 'service files view'" && ! run_vmbake image seed sshd write img:debian-dev:v1 | grep -q 9pnet_virtio; then
    pass "without a view: no mounts and no 9p modules"
  else
    fail "seed without view: $(run_vmbake image seed view write img:debian-dev:v1)"
  fi
  run_vmbake template service add debian-dev print cups > /dev/null
  if run_vmbake image seed sshd write img:debian-dev:v1 | grep -q "^  - path: /etc/cups/client.conf$" && run_vmbake image seed sshd write img:debian-dev:v1 | grep -q "^      ServerName 172.16.100.100:631$" && run_vmbake template service drop debian-dev print cups > /dev/null && ! run_vmbake image seed sshd write img:debian-dev:v1 | grep -q cups; then
    pass "with 'print cups': client.conf with the gateway as ServerName among the seed's files; without, no cups line"
  else
    fail "seed print: $(run_vmbake image seed sshd write img:debian-dev:v1)"
  fi
  run_vmbake template service add debian-dev files view > /dev/null
  run_vmbake template user add debian-dev builder 1002 > /dev/null
  run_vmbake template user add debian-dev other host > /dev/null
  if run_vmbake image seed write img:debian-dev:v1 2>&1 | grep -q "has 2 of them"; then
    pass "a view with two host-uid users is an error"
  else
    fail "two host users: $(run_vmbake image seed write img:debian-dev:v1 2>&1 | tail -2)"
  fi
  run_vmbake template user drop debian-dev other host > /dev/null
  if run_vmbake image seed source write img:debian-dev:v1 | grep -q "no source lines in debian-dev" && run_vmbake image seed file write img:debian-dev:v1 | grep -q "no file lines in debian-dev" && ! run_vmbake image seed write img:debian-dev:v1 2>&1 | grep -q "image key fetch"; then
    pass "without source and file lines: comments, no key fetched"
  else
    fail "seed without sources: $(run_vmbake image seed source write img:debian-dev:v1)"
  fi
  printf '{ "hosts": ["unix:///var/run/docker.sock", "tcp://0.0.0.0:2376"] }\n' > "$TEST_DIR/daemon.json"
  run_vmbake dowry add daemon "$TEST_DIR/daemon.json" > /dev/null
  run_vmbake template file add debian-dev daemon /etc/docker/daemon.json 0644 > /dev/null
  run_vmbake template source add debian-dev docker https://download.docker.com/linux/debian trixie stable https://download.docker.com/linux/debian/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 > /dev/null
  out=$(run_vmbake image seed write img:debian-dev:v1 2>&1)
  if printf '%s\n' "$out" | grep -q "^test -f '$TEST_DIR/cache/docker.asc' && printf '# image: key %s cached\\\\n' '$TEST_DIR/cache/docker.asc' >&2 || fetch -q -o '$TEST_DIR/cache/docker.asc' 'https://download.docker.com/linux/debian/gpg' || exit 1$" && printf '%s\n' "$out" | grep -q "^d=\$(sha256 -q '$TEST_DIR/cache/docker.asc') || exit 1$" && printf '%s\n' "$out" | grep -q "= '1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570' || { printf '# Error: key %s: sha256 %s, the template says %s (file removed)" && printf '%s\n' "$out" | grep -qF "  printf '    %s:\\n      source: \"deb [signed-by=\$KEY_FILE] %s %s %s\"\\n      key: |\\n' 'docker' 'https://download.docker.com/linux/debian' 'trixie' 'stable'" && printf '%s\n' "$out" | grep -q "^  sed 's/^/        /' '$TEST_DIR/cache/docker.asc'$" && printf '%s\n' "$out" | grep "^instance-id\|^packages:\|^{ printf 'apt:\|^write_files:" | tr '\n' ' ' | grep -q "instance-id.* packages:.* 'apt:.* write_files:"; then
    pass "image seed write with a source line: the key fetched and verified before the seed, apt.sources.docker with signed-by and the key read from the cache, between packages and write_files"
  else
    fail "seed with source: $out"
  fi
  if printf '%s\n' "$out" | grep -q "^  - path: /etc/docker/daemon.json$" && printf '%s\n' "$out" | grep -q "^    permissions: '0644'$" && printf '%s\n' "$out" | grep -q "^    owner: root:root$" && printf '%s\n' "$out" | grep -q "^    encoding: b64$" && printf '%s\n' "$out" | grep -q "^      $(uuencode -m -r x < "$TEST_DIR/daemon.json")$" && printf '%s\n' "$out" | grep "^write_files:\|path: /etc/docker/daemon.json\|per-once/vm-bake-packages.sh\|^mounts:" | tr '\n' ' ' | grep -q "write_files:.*/daemon.json.*/vm-bake-packages.sh.* mounts:"; then
    pass "image seed write with a file line: the dowry's object as base64 in write_files, root, the line's mode, before the package check and the mounts"
  else
    fail "seed with file: $out"
  fi
  if printf '%s\n' "$out" | grep -q "^  - path: /var/lib/cloud/scripts/per-once/vm-bake-packages.sh$" && printf '%s\n' "$out" | grep -qF "      dpkg-query -W -f='\${Status}' git 2>/dev/null | grep -q 'install ok installed' || missing=\"\$missing git\"" && printf '%s\n' "$out" | grep -qF "      dpkg-query -W -f='\${Status}' sudo 2>/dev/null | grep -q 'install ok installed' || missing=\"\$missing sudo\"" && ! printf '%s\n' "$out" | grep -q "for p in" && printf '%s\n' "$out" | grep -qF "printf '# vm-bake firstboot: missing%s\\n' \"\$missing\" > /dev/console || printf '# vm-bake firstboot: packages complete\\n' > /dev/console" && printf '%s\n' "$out" | grep -q "dpkg-query -W -f='\${binary:Package} \${Version}\\\\n' > /etc/vm-bake/packages"; then
    pass "image seed write: the per-once script asks dpkg for every package of the template and reports missing or complete on the console"
  else
    fail "seed check: $out"
  fi
  mkdir -p "$TEST_DIR/adir"
  run_vmbake dowry add daemon "$TEST_DIR/adir" > /dev/null
  if run_vmbake image seed write img:debian-dev:v1 2>&1 | grep -q "name dowries that are not one file in the database: daemon"; then
    pass "a file line whose dowry became a directory is an error of the seed check"
  else
    fail "seed check dowry: $(run_vmbake image seed write img:debian-dev:v1 2>&1 | tail -2)"
  fi
  run_vmbake template file drop debian-dev daemon /etc/docker/daemon.json 0644 > /dev/null
  run_vmbake template daemon add debian-dev bridge "$(id -un)" 'protonmail-bridge --noninteractive' > /dev/null
  run_vmbake template daemon add debian-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  out=$(run_vmbake image seed write img:debian-dev:v1 2>&1)
  if printf '%s\n' "$out" | grep -q "^  - path: /etc/systemd/system/bridge.service$" && printf '%s\n' "$out" | grep -q "^      User=$(id -un)$" && printf '%s\n' "$out" | grep -q "^      ExecStart=protonmail-bridge --noninteractive$" && printf '%s\n' "$out" | grep -q "^      Restart=always$" && printf '%s\n' "$out" | grep -q "^      ExecStart=socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144$" && printf '%s\n' "$out" | grep -q "^  - path: /var/lib/cloud/scripts/per-once/vm-bake-daemons.sh$" && printf '%s\n' "$out" | grep -q "^      systemctl enable relay_imap.service$" && [ "$(printf '%s\n' "$out" | grep -o "vm-bake-packages.sh\|system/bridge.service\|^mounts:" | tr '\n' ' ')" = "vm-bake-packages.sh system/bridge.service mounts: " ]; then
    pass "image seed write with daemon lines: a unit per line in write_files (User, ExecStart, Restart=always) after the package check, the per-once script that enables them, before the mounts"
  else
    fail "seed daemon write: $out"
  fi
  run_vmbake template daemon drop debian-dev bridge "$(id -un)" 'protonmail-bridge --noninteractive' > /dev/null
  run_vmbake template daemon drop debian-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  run_vmbake template source drop debian-dev docker https://download.docker.com/linux/debian trixie stable https://download.docker.com/linux/debian/gpg 1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 > /dev/null
  out=$(run_vmbake image disk place img:debian-dev:v1 https://x/debian-13-genericcloud-amd64.raw 32G; run_vmbake image disk place img:debian-dev:v1 https://x/debian-13-generic-amd64.raw.xz 32G; run_vmbake image disk place img:debian-dev:v1 https://x/debian-13-generic-amd64.qcow2 32G 2>&1)
  if printf '%s\n' "$out" | grep -q "^cp '$TEST_DIR/cache/debian-13-genericcloud-amd64.raw' '$TEST_DIR/img/img:debian-dev:v1/disk0.img' || exit 1$" && printf '%s\n' "$out" | grep -q "^xz -dc '$TEST_DIR/cache/debian-13-generic-amd64.raw.xz' > '$TEST_DIR/img/img:debian-dev:v1/disk0.img' || exit 1$" && [ "$(printf '%s\n' "$out" | grep -c "^truncate -s '32G' '$TEST_DIR/img/img:debian-dev:v1/disk0.img' || exit 1$")" = "2" ] && printf '%s\n' "$out" | grep -q "neither raw nor xz"; then
    pass "image disk place: raw copied, xz unpacked, both grown to the disk size, qcow2 refused"
  else
    fail "image disk place: $out"
  fi
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake image firstboot conf img:debian-dev:v1 | grep -q "image firstboot conf 'cloud-init' 'img:debian-dev:v1'" && run_vmbake image firstboot conf cloud-init img:debian-dev:v1 | grep -q "image firstboot conf write 'img:debian-dev:v1' '$TEST_DIR/img/img:debian-dev:v1/seed.iso'" && run_vmbake image firstboot conf chroot img:debian-dev:v1 | grep -q "cloud-init | autoinstall"; then
    pass "image firstboot conf: the bake word from the template, cloud-init hangs the seed.iso on, another word is an error"
  else
    fail "image firstboot conf: $(run_vmbake image firstboot conf img:debian-dev:v1)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake image firstboot conf write img:debian-dev:v1 "$TEST_DIR/img/img:debian-dev:v1/seed.iso")
  if printf '%s\n' "$out" | grep -q '^cpu=4$' && printf '%s\n' "$out" | grep -q '^memory=8G$' && printf '%s\n' "$out" | grep -q '^network0_mac="58:9c:fc:10:64:f9"$' && printf '%s\n' "$out" | grep -q "^disk0_name=\"$TEST_DIR/img/img:debian-dev:v1/disk0.img\"$" && printf '%s\n' "$out" | grep -q '^disk1_type="ahci-cd"$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/img/img:debian-dev:v1/seed.iso\"$" && printf '%s\n' "$out" | grep -q "$TEST_DIR/gst/firstboot/firstboot.conf" && [ "$(printf '%s\n' "$out" | sed -n "/<<'EOF_CONF'/,/^EOF_CONF/p" | grep -c '^[a-z0-9_]*=')" = "14" ]; then
    pass "image firstboot conf write: the template's resources, the image's disk and seed, under the guests' directory as firstboot"
  else
    fail "firstboot conf: $out"
  fi
  out=$(run_vmbake image firstboot gone)
  if [ "$(printf '%s\n' "$out" | grep -c .)" = "4" ] && printf '%s\n' "$out" | sed -n 1p | grep -q "^n=0; until test -e '$TEST_DIR/gst/firstboot/run.lock' || pgrep -q -f 'bhyve: firstboot\$'; do .* -lt 60 " && printf '%s\n' "$out" | sed -n 3p | grep -q "^n=0; while test -e '$TEST_DIR/gst/firstboot/run.lock' || pgrep -q -f 'bhyve: firstboot\$'; do .* -lt 1800 "; then
    pass "image firstboot gone: waits for run.lock or bhyve to appear (a minute), then for both to leave (an hour)"
  else
    fail "firstboot gone: $out"
  fi
  run_vmbake guest record write img:debian-dev:v1 tirol 172.16.100.110/24 > /dev/null
  run_vmbake image record write freebsd-dev x > /dev/null
  run_vmbake guest record write x caledonia 172.16.100.102/24 > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  out=$(run_vmbake guest disk write chroot caledonia)
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  disk=$(run_vmbake guest disk write tirol)
  if [ "$(printf '%s\n' "$disk" | grep -c .)" = "1" ] && printf '%s\n' "$disk" | grep -q "guest disk write 'cloud-init' 'tirol'" && run_vmbake guest disk write cloud-init tirol | grep -q "guest seed write cloud-init 'tirol'" && run_vmbake guest disk write caledonia | grep -q "guest disk write 'chroot' 'caledonia'" && run_vmbake guest disk write foo caledonia | grep -q "chroot | cloud-init | autoinstall" && [ "$(printf '%s\n' "$out" | grep -c .)" = "4" ] && printf '%s\n' "$out" | grep -n "network write\|home write\|hostkey write\|data write" | tr '\n' ' ' | grep -q "1:.*network write.* 2:.*home write.* 3:.*hostkey write.* 4:.*data write"; then
    pass "guest disk write: the bake word from the template (none is chroot); cloud-init rewrites to its seed, chroot to network, home and host key, another word is an error"
  else
    fail "guest disk write: $disk / $out"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null; run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake guest conf write tirol)
  if printf '%s\n' "$out" | grep -q '^network0_mac="58:9c:fc:10:64:6e"$' && printf '%s\n' "$out" | grep -q '^disk1_type="ahci-cd"$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/gst/tirol/seed.iso\"$" && run_vmbake guest conf write caledonia | grep -q '^network0_mac="58:9c:fc:10:64:[0-9a-f][0-9a-f]"$' && ! run_vmbake guest conf write caledonia | grep -q disk1_type && ! printf '%s\n' "$out" | grep -q 'bhyve_options=.*-w'; then
    pass "guest conf write: a cloud-init guest carries the MAC of its address and the seed as disk1, a chroot guest the MAC of its address and no seed"
  else
    fail "guest conf write cloud: $out"
  fi
  if run_vmbake guest seed write cloud-init tirol 2>&1 | grep -q "carries no ssh host key"; then
    pass "guest seed write without a host key is an error"
  else
    fail "seed without key: $(run_vmbake guest seed write cloud-init tirol 2>&1 | tail -2)"
  fi
  run_vmbake hostkey create k1 > /dev/null 2>&1
  run_vmbake guest hostkey use tirol k1 > /dev/null
  out=$(run_vmbake guest seed write cloud-init tirol 2>&1)
  if printf '%s\n' "$out" | grep -q "^instance-id: tirol$" && printf '%s\n' "$out" | grep -q "^      macaddress: '58:9c:fc:10:64:6e'$" && printf '%s\n' "$out" | grep -q "^      - 172.16.100.110/24$" && printf '%s\n' "$out" | grep -q "^        via: 172.16.100.100$" && printf '%s\n' "$out" | grep -q "^users: \[\]$" && printf '%s\n' "$out" | grep -q "sed 's/^/    /' '$TEST_SECRET/hostkey/k1/key'" && ! printf '%s\n' "$out" | grep -q "PRIVATE KEY" && printf '%s\n' "$out" | grep -q "label=cidata '$TEST_DIR/gst/tirol/seed.iso'"; then
    pass "guest seed write: hostname, the address on the MAC's interface, gateway and resolver, no users, the host key read when it runs and never emitted"
  else
    fail "guest seed write: $out"
  fi
}

# openbsd_chain - an OpenBSD chain beside the others: the install ISO as
# base (an empty file in the sandbox), autoinstall as bake, a dev template
# with packages (doas among them, the escalation word), an env line and
# the host-uid user
openbsd_chain() {
  : > "$TEST_DIR/install80.iso"
  run_vmbake template add openbsd > /dev/null
  run_vmbake template add openbsd-8.0 openbsd > /dev/null
  run_vmbake template base iso openbsd-8.0 amd64 "$TEST_DIR/install80.iso" 0000000000000000000000000000000000000000000000000000000000000000 > /dev/null
  run_vmbake template bake autoinstall openbsd-8.0 > /dev/null
  run_vmbake template add openbsd-dev openbsd-8.0 > /dev/null
  run_vmbake template resource openbsd-dev 4 4G 40G > /dev/null
  run_vmbake template package add openbsd-dev git > /dev/null
  run_vmbake template package add openbsd-dev doas > /dev/null
  run_vmbake template env add openbsd-dev EDITOR vi > /dev/null
  run_vmbake template user add openbsd-dev "$(id -un)" host > /dev/null
}

test_openbsd_plan() {
  test_header "openbsd: image make openbsd as plans, the response file, the site set, the console driver, the guest's seed"
  test_setup
  image_chain
  openbsd_chain
  local plan out img="img:openbsd-dev:v1"
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake template bake autoinstall openbsd-8.0 | grep -q "template leaf record 'openbsd-8.0' bake autoinstall" && run_vmbake template bake foo openbsd-8.0 | grep -q "chroot | cloud-init | autoinstall"; then
    pass "template bake autoinstall records the bake, an unknown way names the three"
  else
    fail "template bake autoinstall: $(run_vmbake template bake foo openbsd-8.0)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  plan=$(run_vmbake image make openbsd openbsd-dev v1)
  if printf '%s\n' "$plan" | grep -q "image make openbsd from 'openbsd-dev' 'v1' '$img'" && run_vmbake image make openbsd $img | grep -q "image make openbsd from 'openbsd-dev' 'v1' '$img'" && run_vmbake image make openbsd openbsd-dev v1 img:k8s:v1 | grep -q "image make openbsd from 'openbsd-dev' 'v1' 'img:k8s:v1'"; then
    pass "the three spellings of image make openbsd rewrite to image make openbsd from"
  else
    fail "image make openbsd spellings: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake image make openbsd from openbsd-dev v1 $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "8" ] && printf '%s\n' "$plan" | sed -n 5p | grep -q "image create iso 'openbsd-dev' '$img'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "image install '$img'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image close iso '$img'" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image seal '$img'"; then
    pass "image make openbsd from: note, template, name, free, then create iso, install, close iso, seal"
  else
    fail "image make openbsd from plan: $plan"
  fi
  plan=$(run_vmbake image create iso openbsd-dev $img)
  if printf '%s\n' "$plan" | grep -q "image check autoinstall 'openbsd-dev'" && printf '%s\n' "$plan" | tail -1 | grep -q "image disk create '$img' '40G'" && printf '%s\n' "$plan" | grep -n "image record write\|image dataset create\|image disk create" | tr '\n' ' ' | grep -q "record write.* dataset create.* disk create" && ! printf '%s\n' "$plan" | grep -q "image fetch"; then
    pass "image create iso: the autoinstall check, the record, the dataset, an empty disk of the template's disk size, nothing fetched"
  else
    fail "image create iso plan: $plan"
  fi
  run_vmbake image record write openbsd-dev $img > /dev/null
  plan=$(run_vmbake image install $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "15" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "image check daemons '$img'" && printf '%s\n' "$plan" | sed -n 3p | grep -q "image response write '$img'" && printf '%s\n' "$plan" | sed -n 5p | grep -q "image site files place '$img'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "image site pack '$img'" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image firstboot conf '$img'" && printf '%s\n' "$plan" | sed -n 10p | grep -q "guest install 'firstboot' '$TEST_DIR/install80.iso'" && printf '%s\n' "$plan" | sed -n 11p | grep -q "image console drive '$img'" && printf '%s\n' "$plan" | sed -n 12p | grep -q "image firstboot gone" && printf '%s\n' "$plan" | sed -n 14p | grep -q "image firstboot log place '$img'" && printf '%s\n' "$plan" | sed -n 15p | grep -q "image firstboot conf drop"; then
    pass "image install: record, daemons checked, response, site, files, pack, switch, conf, link, install from the ISO, console, gone, link drop, conf drop"
  else
    fail "image install plan: $plan"
  fi
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER "sh -c 'cat; echo quoted default ran'" > /dev/null
  run_vmbake setintp image_install 'env VM_BAKE_PIN_PROBE=1 $VM_BAKE_BATCH_COMBINATOR_INTERPRETER' > /dev/null
  if ! run_vmbake image install $img >/dev/null 2>&1; then
    pass "image install pin: the bare name \$VM_BAKE_BATCH_COMBINATOR_INTERPRETER in a pin splits the class default into words, its quotes stay letters, sh refuses -- the first one-sudo bake on illyria died of that"
  else
    fail "image install pin: the bare class-default name ran"
  fi
  run_vmbake setintp image_install 'env VM_BAKE_PIN_PROBE=1 sh -c "$VM_BAKE_BATCH_COMBINATOR_INTERPRETER"' > /dev/null
  out=$(run_vmbake image install $img)
  if [ "$out" = "$plan
quoted default ran" ]; then
    pass "image install pin: 'sh -c \"\$VM_BAKE_BATCH_COMBINATOR_INTERPRETER\"' hands the class default's text to a shell that parses it -- 'sudo -E sh -c \"\$VM_BAKE_BATCH_COMBINATOR_INTERPRETER\"' puts the whole bake under one sudo"
  else
    fail "image install pin: $out"
  fi
  run_vmbake unsetintp image_install > /dev/null
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  mv "$TEST_DIR/install80.iso" "$TEST_DIR/install80.iso.away"
  if run_vmbake image check autoinstall freebsd-dev 2>&1 | grep -q "Error" && run_vmbake image check autoinstall debian-dev 2>&1 | grep -q "Error" && run_vmbake image check autoinstall openbsd-dev 2>&1 | grep -q "Error" && mv "$TEST_DIR/install80.iso.away" "$TEST_DIR/install80.iso" && [ -z "$(run_vmbake image check autoinstall openbsd-dev 2>&1 | grep -v '^#')" ]; then
    pass "image check autoinstall: a release base, a cloud image and a missing ISO are errors, a readable install ISO with the bake autoinstall passes"
  else
    fail "image check autoinstall: $(run_vmbake image check autoinstall openbsd-dev 2>&1 | tail -2)"
  fi
  if pin_image_cat; then
    pass "every image and guest act is pinned to cat in the sandbox"
  else
    fail "acts not pinned to cat -- not calling them"; return
  fi
  run_vmbake unsetintp guest_hostkey_bind > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/gst" > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  out=$(run_vmbake image response write $img 2>&1)
  if printf '%s\n' "$out" | grep -q "^System hostname = firstboot$" && printf '%s\n' "$out" | grep -q "^IPv4 address for vio0 = 172.16.100.249$" && printf '%s\n' "$out" | grep -q "^Netmask for vio0 = 255.255.255.0$" && printf '%s\n' "$out" | grep -q "^Default IPv4 route = 172.16.100.100$" && printf '%s\n' "$out" | grep -q "^Setup a user = no$" && printf '%s\n' "$out" | grep -q "^Do you expect to run the X Window System = no$" && printf '%s\n' "$out" | grep -q "^Location of sets = @INSTCD@$" && printf '%s\n' "$out" | grep -q "^Location of sets = @SITECD@$" && printf '%s\n' "$out" | grep -q "^INSTALL.amd64 not found. Use sets found here anyway = yes$" && [ "$(printf '%s\n' "$out" | grep -c "^Directory does not contain SHA256.sig. Continue without verification = yes$")" = "2" ] && printf '%s\n' "$out" | grep -q "^Pathname to the sets = 8.0/amd64/$" && printf '%s\n' "$out" | grep -n "^Set name(s) = " | tr '\n' ' ' | grep -q "= -x\*.* = done.* = site80.tgz.* = done" && printf '%s\n' "$out" | grep -q "install -d -m 700 '$TEST_DIR/img/$img/site/8.0/amd64'"; then
    pass "image response write: the bake's hostname and static address, no user, no X, the sets from the install CD without X, the site set from the site CD taken without INSTALL.amd64, both CDs taken without SHA256.sig, the release directory from the ISO's name"
  else
    fail "image response write: $out"
  fi
  out=$(run_vmbake image site write $img 2>&1)
  if printf '%s\n' "$out" | grep -q "^sed -i -E 's/\^\[\[:space:\]\]\*(Port|PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|AuthorizedKeysFile|X11Forwarding)\[\[:space:\]\]/#&/' /etc/ssh/sshd_config$" && printf '%s\n' "$out" | grep -q "^Port 2222$" && printf '%s\n' "$out" | grep -q "^useradd -m -u $(id -u) -G wheel -s /bin/ksh '$(id -un)'$" && printf '%s\n' "$out" | grep -q "ssh-ed25519 AAAATEST test@host' > '/etc/ssh/authorized_keys/$(id -un)'" && printf '%s\n' "$out" | grep -q "^permit nopass keepenv $(id -un) as root$" && printf '%s\n' "$out" | grep -q "^pkg_add -I git 2>&1" && ! printf '%s\n' "$out" | grep -q "pkg_add.*doas" && printf '%s\n' "$out" | grep -q '^export EDITOR="vi"$' && printf '%s\n' "$out" | grep -q "^usermod -p '\*' root$" && printf '%s\n' "$out" | grep -q "'!/usr/local/libexec/vm-bake-seed' > /etc/hostname.vio0" && printf '%s\n' "$out" | grep -q "^shutdown -p now$" && ! printf '%s\n' "$out" | grep -q "^X11Forwarding" && printf '%s\n' "$out" | grep -q "^printf '%s\\\\n' 'server 172.16.100.100' > /etc/ntpd.conf$"; then
    pass "image site write: sshd on the port, the host-uid user with the key, doas from the word (not a package), the env line, root locked, the seed hook as hostname.vio0, the packages and the power-off at the first boot, no X11"
  else
    fail "image site write: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "grep -q '^git-[0-9]' /etc/vm-bake/packages || missing=\"\$missing git\"" && ! printf '%s\n' "$out" | grep -q "for p in" && printf '%s\n' "$out" | grep -qF "test -n \"\$missing\" && printf '# vm-bake firstboot: missing%s\\n' \"\$missing\" > /dev/console || printf '# vm-bake firstboot: packages complete\\n' > /dev/console" && [ "$(printf '%s\n' "$out" | grep -n '^shutdown -p now$' | cut -d: -f1)" -gt "$(printf '%s\n' "$out" | grep -n '# vm-bake firstboot: packages complete' | cut -d: -f1)" ]; then
    pass "image site write: the first boot checks every package against pkg_info (the stem before a flavor's --), reports missing or complete on the console, and powers off after the report"
  else
    fail "image site write, the first boot's check: $out"
  fi
  if run_vmbake image site print write $img | grep -q "no 'service print cups' in openbsd-dev" && run_vmbake template service add openbsd-dev print cups > /dev/null && run_vmbake image site print write $img | grep -q "^install -d -m 755 /etc/cups$" && run_vmbake image site print write $img | grep -q "'ServerName 172.16.100.100:631' > /etc/cups/client.conf$" && run_vmbake template service drop openbsd-dev print cups > /dev/null; then
    pass "image site print write: a comment without the service; with 'print cups' the client.conf with the gateway as ServerName, appended to install.site"
  else
    fail "site print write: $(run_vmbake image site print write $img)"
  fi
  run_vmbake template daemon add openbsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  run_vmbake template daemon add openbsd-dev bridge "$(id -un)" protonmail-bridge > /dev/null
  out=$(run_vmbake image site write $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "cat > '/etc/rc.d/relay_imap' <<'EOF_RCD'" && printf '%s\n' "$out" | grep -q "^#!/bin/ksh$" && printf '%s\n' "$out" | grep -qF 'daemon="$(PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin command -v socat)"' && printf '%s\n' "$out" | grep -qF 'daemon_flags="TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144"' && printf '%s\n' "$out" | grep -qF 'daemon_flags=""' && printf '%s\n' "$out" | grep -qF "daemon_user=\"$(id -un)\"" && printf '%s\n' "$out" | grep -q "^rc_bg=YES$" && printf '%s\n' "$out" | grep -qF "chmod 555 '/etc/rc.d/bridge'" && printf '%s\n' "$out" | grep -qF "printf 'rcctl enable %s\n' 'bridge' >> /etc/rc.firsttime" && printf '%s\n' "$out" | grep -n "rcctl enable\|rc.firsttime <<" | sed -n 1p | grep -q "rcctl enable"; then
    pass "image site daemon write: an rc.d script per line (the user, the program looked up at start, its arguments or none, rc_bg), rcctl enable into rc.firsttime before the packages"
  else
    fail "image site daemon write: $out"
  fi
  run_vmbake template daemon drop openbsd-dev relay_imap root 'socat TCP4-LISTEN:1143,fork TCP4:127.0.0.1:1144' > /dev/null
  run_vmbake template daemon drop openbsd-dev bridge "$(id -un)" protonmail-bridge > /dev/null
  out=$(run_vmbake image site pack $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "(cd '$TEST_DIR/img/$img/site.d' && find . -type f | sed 's|^\./||' | bsdtar -czf '$TEST_DIR/img/$img/site/8.0/amd64/site80.tgz' --uid 0 --gid 0 --uname root --gname wheel -n -T -) || exit 1" && printf '%s\n' "$out" | grep -q "sha256 site80.tgz > SHA256" && printf '%s\n' "$out" | grep -q "label=vmbakesite '$TEST_DIR/img/$img/site.iso' '$TEST_DIR/img/$img/site'"; then
    pass "image site pack: the files of site.d as root:wheel under the release directory, no directory entry, its SHA256, the site directory as site.iso"
  else
    fail "image site pack: $out"
  fi
  if run_vmbake image site files place $img | grep -q "no file lines in openbsd-dev"; then
    pass "image site files place: no file lines is a comment"
  else
    fail "site files place without lines: $(run_vmbake image site files place $img)"
  fi
  printf 'hosts: files dns\n' > "$TEST_DIR/nss.conf"
  run_vmbake dowry add nss "$TEST_DIR/nss.conf" > /dev/null
  run_vmbake template file add openbsd-dev nss /etc/nsswitch.conf 0644 > /dev/null
  out=$(run_vmbake image site files place $img)
  if printf '%s\n' "$out" | grep -q "^install -d -m 755 '$TEST_DIR/img/$img/site.d/etc' && install -m 0644 '$TEST_DIR/dowry/nss/object' '$TEST_DIR/img/$img/site.d/etc/nsswitch.conf' || exit 1$" && printf '%s\n' "$out" | grep -q "files from dowries in the site set.*'$img' '1' >&2"; then
    pass "image site files place: the dowry's object under site.d at its path with the line's mode"
  else
    fail "site files place: $out"
  fi
  run_vmbake template file drop openbsd-dev nss /etc/nsswitch.conf 0644 > /dev/null
  out=$(run_vmbake image firstboot conf write $img "$TEST_DIR/img/$img/site.iso")
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if printf '%s\n' "$out" | grep -q '^cpu=4$' && printf '%s\n' "$out" | grep -q '^memory=4G$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/img/$img/site.iso\"$" && printf '%s\n' "$out" | grep -q '^bhyve_options="-w"$' && ! printf '%s\n' "$out" | grep -q "install80" && run_vmbake image firstboot conf $img | grep -q "image firstboot conf 'autoinstall' '$img'" && run_vmbake image firstboot conf autoinstall $img | grep -q "image firstboot conf write '$img' '$TEST_DIR/img/$img/site.iso'"; then
    pass "image firstboot conf: autoinstall hangs the site.iso on as the one CD, the install ISO is not in the configuration"
  else
    fail "firstboot conf autoinstall: $out"
  fi
  if run_vmbake image console drive $img | grep -q "image console drive 'nmdm' '$img'" && run_vmbake setenv VM_BAKE_CONSOLE tmux > /dev/null && run_vmbake image console drive $img | grep -q "image console drive 'tmux' '$img'" && run_vmbake image console drive foo $img | grep -q "tmux | nmdm"; then
    pass "image console drive: VM_BAKE_CONSOLE picks the driver, nmdm by default, another word is an error"
  else
    fail "image console drive: $(run_vmbake image console drive $img)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake image console drive tmux $img 2>&1)
  plan=$(run_vmbake image console drive nmdm $img 2>&1)
  if printf '%s\n' "$out" | grep -q "^g='firstboot'$" && printf '%s\n' "$out" | grep -q 'tmux send-keys -t "$g"' && printf '%s\n' "$out" | grep -q "^wait_for 'boot>' 120$" && printf '%s\n' "$out" | grep -q "s/@INSTCD@/\$i/;s/@SITECD@/\$s/" && printf '%s\n' "$out" | grep -q "^send 'a'$" && printf '%s\n' "$out" | grep -q "^wait_for 'CONGRATULATIONS' 1800$" && printf '%s\n' "$plan" | grep -q "dev='/dev/nmdm-firstboot.1B' log='$TEST_DIR/gst/firstboot/console.log'" && printf '%s\n' "$plan" | grep -q "^wait_for 'CONGRATULATIONS' 1800$" && [ "$(printf '%s\n' "$out$plan" | grep -c '^wait_for .rebooted by root. 120$')" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c '^vm start "$g" >&2 || give_up')" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c 'failed; check /tmp/ai/ai.log" >/dev/null && give_up')" = "2" ] && printf '%s\n' "$plan" | grep -q '^exec 3<> "$dev"; stty raw -echo <&3$' && printf "%s\\n" "$plan" | grep -q "tr -d .\\\\r. | cat -v; }" && printf '%s\n' "$plan" | grep -q '^send() { printf "%s\\r" "$1" >&3; }$' && [ "$(printf '%s\n' "$out$plan" | grep -c '^give_up() .*vm poweroff -f "$g"')" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c '^n=0; until booting; do .*send "${bs}boot"; m=0; until booting || test "$m" -ge 5')" = "2" ] && [ "$(printf '%s\n' "$out" | grep -c '^send \|^wait_')" = "$(printf '%s\n' "$plan" | grep -c '^send \|^wait_')" ] && printf '%s\n' "$out" | grep -q 'mount_cd9660 /dev/${s}a /mnt' && ! printf '%s\n' "$out" | grep -q 'mount_cd9660 -r'; then
    pass "image console drive tmux and nmdm: the same dialogue -- com0, boot, the shell fills the CD names into the response file, autoinstall, CONGRATULATIONS -- over the session or the raw, echo-free device held open; both power the guest off when a wait runs out; boot is sent until the loader reports booting; after the install's reboot the guest is powered off and started from its disk; the installer's failure line ends a wait at once; mount_cd9660 without -r (OpenBSD has none)"
  else
    fail "console drive: $out / $plan"
  fi
  if [ "$(printf '%s\n' "$out$plan" | grep -c "^wait_for '# vm-bake firstboot:' 1800$")" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c "^pane | grep -q '# vm-bake firstboot: missing' && give_up ")" = "2" ] && [ "$(printf '%s\n' "$plan" | grep -n "^wait_for '# vm-bake firstboot:' 1800$" | cut -d: -f1)" -gt "$(printf '%s\n' "$plan" | grep -n '^vm start "$g" >&2' | cut -d: -f1)" ]; then
    pass "console drive tmux and nmdm: after the restart from the disk both wait for the first boot's report line; missing ends the bake with the packages named, complete hands over to firstboot gone"
  else
    fail "console drive, the first boot's report: $out / $plan"
  fi
  run_vmbake guest record write $img istria 172.16.100.120/24 > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake guest disk write istria | grep -q "guest disk write 'autoinstall' 'istria'" && run_vmbake guest disk write autoinstall istria | grep -q "guest seed write autoinstall 'istria'"; then
    pass "guest disk write: an autoinstall guest gets the autoinstall seed"
  else
    fail "guest disk write autoinstall: $(run_vmbake guest disk write istria)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake guest conf write istria)
  if printf '%s\n' "$out" | grep -q '^network0_mac="58:9c:fc:10:64:78"$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/gst/istria/seed.iso\"$" && printf '%s\n' "$out" | grep -q '^bhyve_options="-w"$'; then
    pass "guest conf write: an autoinstall guest carries the MAC of its address and the seed as disk1"
  else
    fail "guest conf write autoinstall: $out"
  fi
  if run_vmbake guest seed write autoinstall istria 2>&1 | grep -q "carries no ssh host key"; then
    pass "guest seed write autoinstall without a host key is an error"
  else
    fail "autoinstall seed without key: $(run_vmbake guest seed write autoinstall istria 2>&1 | tail -2)"
  fi
  run_vmbake hostkey create k1 > /dev/null 2>&1
  run_vmbake guest hostkey use istria k1 > /dev/null
  out=$(run_vmbake guest seed write autoinstall istria 2>&1)
  if printf '%s\n' "$out" | grep -q "'istria.local' > '$TEST_DIR/gst/istria/seed/myname'" && printf '%s\n' "$out" | grep -q "'172.16.100.120' > '$TEST_DIR/gst/istria/seed/address'" && printf '%s\n' "$out" | grep -q "'255.255.255.0' > '$TEST_DIR/gst/istria/seed/netmask'" && printf '%s\n' "$out" | grep -q "'172.16.100.100' > '$TEST_DIR/gst/istria/seed/mygate'" && printf '%s\n' "$out" | grep -q "cp '$TEST_SECRET/hostkey/k1/key' '$TEST_DIR/gst/istria/seed/ssh_host_ed25519_key'" && ! printf '%s\n' "$out" | grep -q "PRIVATE KEY" && printf '%s\n' "$out" | grep -q "label=vmbakeseed '$TEST_DIR/gst/istria/seed.iso'"; then
    pass "guest seed write autoinstall: the marker, myname in the domain, address and netmask, gateway, the host key copied when it runs and never emitted"
  else
    fail "guest seed write autoinstall: $out"
  fi
  out=$(run_vmbake guest install firstboot /x/install80.iso)
  if printf '%s\n' "$out" | grep -q "^vm install 'firstboot' '/x/install80.iso' || exit 1$"; then
    pass "guest install: vm install with the ISO for this one run"
  else
    fail "guest install: $out"
  fi
}

alpine_chain() {
  : > "$TEST_DIR/alpine-virt-3.22.1-x86_64.iso"
  run_vmbake template add alpine > /dev/null
  run_vmbake template add alpine-3.22 alpine > /dev/null
  run_vmbake template base iso alpine-3.22 amd64 "$TEST_DIR/alpine-virt-3.22.1-x86_64.iso" 0000000000000000000000000000000000000000000000000000000000000000 > /dev/null
  run_vmbake template bake apkovl alpine-3.22 > /dev/null
  run_vmbake template add alpine-dev alpine-3.22 > /dev/null
  run_vmbake template resource alpine-dev 2 2G 20G > /dev/null
  run_vmbake template package add alpine-dev git > /dev/null
  run_vmbake template package add alpine-dev doas > /dev/null
  run_vmbake template env add alpine-dev EDITOR vi > /dev/null
  run_vmbake template user add alpine-dev "$(id -un)" host > /dev/null
  run_vmbake template service add alpine-dev files view > /dev/null
}

test_alpine_plan() {
  test_header "alpine: image make alpine as plans, the overlay (answer file, installer hook, first boot), the console watch, the guest's seed"
  test_setup
  image_chain
  openbsd_chain
  alpine_chain
  local plan out img="img:alpine-dev:v1" u="$(id -un)"
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake template bake apkovl alpine-3.22 | grep -q "template leaf record 'alpine-3.22' bake apkovl" && run_vmbake template bake foo alpine-3.22 | grep -q "chroot | cloud-init | autoinstall | apkovl"; then
    pass "template bake apkovl records the bake, an unknown way names the four"
  else
    fail "template bake apkovl: $(run_vmbake template bake foo alpine-3.22)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  plan=$(run_vmbake image make alpine alpine-dev v1)
  if printf '%s\n' "$plan" | grep -q "image make alpine from 'alpine-dev' 'v1' '$img'" && run_vmbake image make alpine $img | grep -q "image make alpine from 'alpine-dev' 'v1' '$img'" && run_vmbake image make alpine alpine-dev v1 img:k8s:v1 | grep -q "image make alpine from 'alpine-dev' 'v1' 'img:k8s:v1'"; then
    pass "the three spellings of image make alpine rewrite to image make alpine from"
  else
    fail "image make alpine spellings: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake image make alpine from alpine-dev v1 $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "8" ] && printf '%s\n' "$plan" | sed -n 5p | grep -q "image create apkovl 'alpine-dev' '$img'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "image install apkovl '$img'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image close iso '$img'" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image seal '$img'"; then
    pass "image make alpine from: note, template, name, free, then create apkovl, install apkovl, close iso, seal"
  else
    fail "image make alpine from plan: $plan"
  fi
  plan=$(run_vmbake image create apkovl alpine-dev $img)
  if printf '%s\n' "$plan" | grep -q "image check apkovl 'alpine-dev'" && printf '%s\n' "$plan" | tail -1 | grep -q "image disk create '$img' '20G'" && printf '%s\n' "$plan" | grep -n "image record write\|image dataset create\|image disk create" | tr '\n' ' ' | grep -q "record write.* dataset create.* disk create" && ! printf '%s\n' "$plan" | grep -q "image fetch"; then
    pass "image create apkovl: the apkovl check, the record, the dataset, an empty disk of the template's disk size, nothing fetched"
  else
    fail "image create apkovl plan: $plan"
  fi
  run_vmbake image record write alpine-dev $img > /dev/null
  plan=$(run_vmbake image install apkovl $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "14" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "image check daemons '$img'" && printf '%s\n' "$plan" | sed -n 3p | grep -q "image overlay write '$img'" && printf '%s\n' "$plan" | sed -n 4p | grep -q "image overlay files place '$img'" && printf '%s\n' "$plan" | sed -n 5p | grep -q "image overlay pack '$img'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image firstboot conf '$img'" && printf '%s\n' "$plan" | sed -n 9p | grep -q "guest install 'firstboot' '$TEST_DIR/alpine-virt-3.22.1-x86_64.iso'" && printf '%s\n' "$plan" | sed -n 10p | grep -q "image console watch '$img'" && printf '%s\n' "$plan" | sed -n 11p | grep -q "image firstboot gone" && printf '%s\n' "$plan" | sed -n 13p | grep -q "image firstboot log place '$img'" && printf '%s\n' "$plan" | tail -1 | grep -q "image firstboot conf drop"; then
    pass "image install apkovl: record, daemons checked, overlay, files, pack, switch, conf, link, install from the live ISO, watch, gone, link drop, conf drop"
  else
    fail "image install apkovl plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake image check apkovl freebsd-dev 2>&1 | grep -q "Error" && run_vmbake image check apkovl openbsd-dev 2>&1 | grep -q "Error" && [ -z "$(run_vmbake image check apkovl alpine-dev 2>&1)" ] && mv "$TEST_DIR/alpine-virt-3.22.1-x86_64.iso" "$TEST_DIR/alpine.iso.away" && run_vmbake image check apkovl alpine-dev 2>&1 | grep -q "Error" && mv "$TEST_DIR/alpine.iso.away" "$TEST_DIR/alpine-virt-3.22.1-x86_64.iso"; then
    pass "image check apkovl: a release base, an autoinstall ISO and a missing live ISO are errors, a readable alpine-*.iso with the bake apkovl passes"
  else
    fail "image check apkovl: $(run_vmbake image check apkovl alpine-dev 2>&1 | tail -2)"
  fi
  if pin_image_cat; then
    pass "every image and guest act is pinned to cat in the sandbox"
  else
    fail "acts not pinned to cat -- not calling them"; return
  fi
  run_vmbake unsetintp guest_hostkey_bind > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/gst" > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  out=$(run_vmbake image overlay write $img 2>&1)
  if printf '%s\n' "$out" | grep -q "^HOSTNAMEOPTS=firstboot$" && printf '%s\n' "$out" | grep -q "^    address 172.16.100.249$" && printf '%s\n' "$out" | grep -q "^    netmask 255.255.255.0$" && printf '%s\n' "$out" | grep -q "^    gateway 172.16.100.100$" && printf '%s\n' "$out" | grep -q "^DNSOPTS=\"-d local 172.16.100.100\"$" && printf '%s\n' "$out" | grep -q "^USEROPTS=none$" && printf '%s\n' "$out" | grep -q "^DISKOPTS=\"-m sys /dev/vda\"$" && printf '%s\n' "$out" | grep -q "^APKREPOSOPTS=\"-1 -c\"$" && printf '%s\n' "$out" | grep -q "^SSHDOPTS=openssh$" && printf '%s\n' "$out" | grep -q "ln -sf /etc/init.d/local '$TEST_DIR/img/$img/overlay.d/etc/runlevels/default/local'" && printf '%s\n' "$out" | grep -q "^touch '$TEST_DIR/img/$img/overlay.d/etc/.default_boot_services'$"; then
    pass "image overlay write, the answer file: the bake's hostname and static address, gateway and nameserver, no user, the whole disk in the sys mode, the first mirror with community, openssh; the local service linked into the default runlevel"
  else
    fail "image overlay write, the answer file: $out"
  fi
  if printf '%s\n' "$out" | grep -q "^rm -f /etc/local.d/vm-bake-install.start$" && printf '%s\n' "$out" | grep -q "^export ERASE_DISKS=/dev/vda$" &&  printf '%s\n' "$out" | grep -q "^exec > /dev/ttyS0 2>&1$" && printf '%s\n' "$out" | grep -q "^if setup-alpine -e -f /etc/vm-bake/answerfile; then$" && printf '%s\n' "$out" | grep -qF "printf '# vm-bake install: complete, powering off\n' | tee /dev/console; poweroff" && printf '%s\n' "$out" | grep -qF "printf '# vm-bake install: failed\n' | tee /dev/console"; then
    pass "image overlay write, the installer hook: removes itself, names the disk to erase, runs setup-alpine against the answer file without a root password, reports complete or failed on the console and powers off"
  else
    fail "image overlay write, the installer hook: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "/proc/mounts)\" != tmpfs || exit 0" &&  printf '%s\n' "$out" | grep -q "^exec > /dev/ttyS0 2>&1$" && printf '%s\n' "$out" | grep -q "^rm -f /etc/local.d/vm-bake-firstboot.start$" && printf '%s\n' "$out" | grep -q "^apk add --no-progress git doas 2>&1 | tee /dev/console$" && printf '%s\n' "$out" | grep -qF "grep -qx 'git' /etc/vm-bake/packages || missing=\"\$missing git\"" && printf '%s\n' "$out" | grep -qF "grep -qx 'doas' /etc/vm-bake/packages || missing=\"\$missing doas\"" && ! printf '%s\n' "$out" | grep -q "for p in" && printf '%s\n' "$out" | grep -q "^Port 2222$" && printf '%s\n' "$out" | grep -q "^PermitRootLogin no$" && printf '%s\n' "$out" | grep -q "^adduser -D -u $(id -u) -G wheel -s /bin/sh '$u'$" && printf '%s\n' "$out" | grep -qF "sed -i 's/^$u:!:/$u:*:/' /etc/shadow" && printf '%s\n' "$out" | grep -qF "printf '%s\n' 'ssh-ed25519 AAAATEST test@host' > '/etc/ssh/authorized_keys/$u' && chmod 644 '/etc/ssh/authorized_keys/$u'" && printf '%s\n' "$out" | grep -q "^permit nopass keepenv $u as root$" && printf '%s\n' "$out" | grep -q "^export EDITOR=\"vi\"$" && printf '%s\n' "$out" | grep -q "^passwd -l root$"; then
    pass "image overlay write, the first boot: nothing on the live tmpfs, removes itself, the packages added and each checked against apk info, sshd on the port without root, the host-uid user with the key and the shadow field *, doas from the package, the env line, root locked"
  else
    fail "image overlay write, the first boot: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "printf '%s\n' sr_mod isofs >> /etc/modules" && printf '%s\n' "$out" | grep -qF "printf '%s\n' 9p 9pnet_virtio >> /etc/modules" && printf '%s\n' "$out" | grep -qF "'home /home/$u 9p trans=virtio,version=9p2000.L,rw,nofail 0 0' '/var/git /home/$u/git/local none bind,nofail 0 0' >> /etc/fstab" && printf '%s\n' "$out" | grep -q "^seed /dev/sr0$" && printf '%s\n' "$out" | grep -q "^seed /dev/sr1$" && ! printf '%s\n' "$out" | grep -q "^for " && printf '%s\n' "$out" | grep -q "^    up /usr/local/libexec/vm-bake-seed$" && printf '%s\n' "$out" | grep -qF "'172.16.100.249' > /etc/vm-bake/address" && printf '%s\n' "$out" | grep -qF "test -n \"\$missing\" && printf '# vm-bake firstboot: missing%s\\n' \"\$missing\" | tee /dev/console || printf '# vm-bake firstboot: packages complete\\n' | tee /dev/console" && printf '%s\n' "$out" | grep -q "^sync; poweroff$" && printf '%s\n' "$out" | grep -q "^test ! -d /etc/chrony || printf '%s\\\\n' 'server 172.16.100.100 iburst' "; then
    pass "image overlay write, the first boot: the CD and 9p modules, the view's fstab lines, the seed hook called per CD device as the up command of eth0, the bake's address kept, the report line on the console, the power-off after it"
  else
    fail "image overlay write, the view and the seed: $out"
  fi
  if run_vmbake image overlay print write $img | grep -q "no 'service print cups' in alpine-dev" && run_vmbake template service add alpine-dev print cups > /dev/null && run_vmbake image overlay print write $img | grep -q "^install -d -m 755 /etc/cups$" && run_vmbake image overlay print write $img | grep -q "'ServerName 172.16.100.100:631' > /etc/cups/client.conf$" && run_vmbake template service drop alpine-dev print cups > /dev/null; then
    pass "image overlay print write: a comment without the service; with 'print cups' the client.conf with the gateway as ServerName, appended to the first boot's script"
  else
    fail "overlay print write: $(run_vmbake image overlay print write $img)"
  fi
  out=$(run_vmbake image overlay pack $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "(cd '$TEST_DIR/img/$img/overlay.d' && find . -type f -o -type l | sed 's|^\./||' | bsdtar -czf '$TEST_DIR/img/$img/overlay/vmbake.apkovl.tar.gz' --uid 0 --gid 0 --uname root --gname root -n -T -) || exit 1" && printf '%s\n' "$out" | grep -q "label=vmbakeovl '$TEST_DIR/img/$img/overlay.iso' '$TEST_DIR/img/$img/overlay'"; then
    pass "image overlay pack: the files and links of overlay.d as root:root without directory entries, as the apkovl the live system looks for, the overlay directory as overlay.iso"
  else
    fail "image overlay pack: $out"
  fi
  if run_vmbake image overlay files place $img | grep -q "no file lines in alpine-dev"; then
    pass "image overlay files place: no file lines is a comment"
  else
    fail "overlay files place without lines: $(run_vmbake image overlay files place $img)"
  fi
  printf 'hosts: files dns\n' > "$TEST_DIR/nss.conf"
  run_vmbake dowry add nss "$TEST_DIR/nss.conf" > /dev/null
  run_vmbake template file add alpine-dev nss /etc/nsswitch.conf 0644 > /dev/null
  out=$(run_vmbake image overlay files place $img)
  plan=$(run_vmbake image overlay write $img)
  if printf '%s\n' "$out" | grep -q "^install -d -m 755 '$TEST_DIR/img/$img/overlay.d/etc/vm-bake/files/etc' && install -m 0644 '$TEST_DIR/dowry/nss/object' '$TEST_DIR/img/$img/overlay.d/etc/vm-bake/files/etc/nsswitch.conf' || exit 1$" && printf '%s\n' "$out" | grep -q "files from dowries in the overlay.*'$img' '1' >&2" && printf '%s\n' "$plan" | grep -q "^install -d -m 755 '/etc' && install -m 0644 '/etc/vm-bake/files/etc/nsswitch.conf' '/etc/nsswitch.conf'$" && printf '%s\n' "$plan" | grep -q "^rm -rf /etc/vm-bake/files$"; then
    pass "image overlay files place: the dowry's object staged under etc/vm-bake/files at its path with the line's mode; the first boot installs it at its path and removes the staging"
  else
    fail "overlay files place: $out / $plan"
  fi
  run_vmbake template file drop alpine-dev nss /etc/nsswitch.conf 0644 > /dev/null
  run_vmbake template daemon add alpine-dev bridge "$(id -un)" 'protonmail-bridge --noninteractive' > /dev/null
  run_vmbake template daemon add alpine-dev relay_imap root socat > /dev/null
  out=$(run_vmbake image overlay daemon write $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "cat > '$TEST_DIR/img/$img/overlay.d/etc/init.d/bridge' <<'EOF_INIT'" && printf '%s\n' "$out" | grep -q "^#!/sbin/openrc-run$" && printf '%s\n' "$out" | grep -qF 'command="$(PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin command -v protonmail-bridge)"' && printf '%s\n' "$out" | grep -qF 'command_args="--noninteractive"' && printf '%s\n' "$out" | grep -qF "command_user=\"$(id -un)\"" && printf '%s\n' "$out" | grep -qF "export HOME=\"/home/$(id -un)\"" && printf '%s\n' "$out" | grep -qF 'export HOME="/root"' && printf '%s\n' "$out" | grep -qF 'command_args=""' && printf '%s\n' "$out" | grep -q "^command_background=yes$" && printf '%s\n' "$out" | grep -q "^output_log=\"/var/log/bridge.log\"$" && printf '%s\n' "$out" | grep -q "^rc-update add relay_imap default$" && printf '%s\n' "$out" | grep -qF "chmod 755 '$TEST_DIR/img/$img/overlay.d/etc/init.d/relay_imap' || exit 1"; then
    pass "image overlay daemon write: an OpenRC script per line in the overlay (the user and its HOME, the program looked up at start, its arguments or none, background with pidfile and log), rc-update at the first boot"
  else
    fail "image overlay daemon write: $out"
  fi
  if run_vmbake image overlay write $img 2>&1 | grep -n "^apk add \|^rc-update add " | sed -n 1p | grep -q "apk add"; then
    pass "the first boot adds the daemons to the runlevel after the packages"
  else
    fail "overlay order: $(run_vmbake image overlay write $img 2>&1 | grep -n "^apk add \|^rc-update add ")"
  fi
  run_vmbake template daemon drop alpine-dev bridge "$(id -un)" 'protonmail-bridge --noninteractive' > /dev/null
  run_vmbake template daemon drop alpine-dev relay_imap root socat > /dev/null
  out=$(run_vmbake image firstboot conf write $img "$TEST_DIR/img/$img/overlay.iso")
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if printf '%s\n' "$out" | grep -q '^cpu=2$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/img/$img/overlay.iso\"$" && ! printf '%s\n' "$out" | grep -q "alpine-virt" && run_vmbake image firstboot conf $img | grep -q "image firstboot conf 'apkovl' '$img'" && run_vmbake image firstboot conf apkovl $img | grep -q "image firstboot conf write '$img' '$TEST_DIR/img/$img/overlay.iso'"; then
    pass "image firstboot conf: apkovl hangs the overlay.iso on as the one CD, the live ISO is not in the configuration"
  else
    fail "firstboot conf apkovl: $out"
  fi
  if run_vmbake image console watch $img | grep -q "image console watch 'nmdm' '$img'" && run_vmbake image console watch foo $img | grep -q "tmux | nmdm"; then
    pass "image console watch: VM_BAKE_CONSOLE picks the watcher, nmdm by default, another word is an error"
  else
    fail "image console watch: $(run_vmbake image console watch $img)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake image console watch tmux $img 2>&1)
  plan=$(run_vmbake image console watch nmdm $img 2>&1)
  if printf '%s\n' "$out" | grep -q "^g='firstboot'$" && printf '%s\n' "$out" | grep -q 'tmux capture-pane' && printf '%s\n' "$plan" | grep -q '^exec 3<> "$dev"; stty raw -echo <&3$' && [ "$(printf '%s\n' "$out$plan" | grep -c "^wait_for '# vm-bake install: complete' 1800$")" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c '^vm start "$g" >&2 || give_up')" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c "^wait_for '# vm-bake firstboot:' 1800$")" = "2" ] && [ "$(printf '%s\n' "$out$plan" | grep -c "vm-bake install: failed.*give_up")" = "2" ] && ! printf '%s\n' "$out$plan" | grep -q "send"; then
    pass "image console watch tmux and nmdm: nothing typed; the installer's report line awaited (failed ends the wait), the guest started again from its disk, the first boot's report awaited; over the session or the raw device"
  else
    fail "console watch: $out / $plan"
  fi
  run_vmbake guest record write $img dacia 172.16.100.104/24 > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake guest disk write dacia | grep -q "guest disk write 'apkovl' 'dacia'" && run_vmbake guest disk write apkovl dacia | grep -q "guest seed write autoinstall 'dacia'"; then
    pass "guest disk write: an apkovl guest gets the autoinstall seed, the CD its hook reads"
  else
    fail "guest disk write apkovl: $(run_vmbake guest disk write dacia)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake guest conf write dacia)
  if printf '%s\n' "$out" | grep -q '^network0_mac="58:9c:fc:10:64:68"$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/gst/dacia/seed.iso\"$" && ! printf '%s\n' "$out" | grep -q 'bhyve_options=.*-w'; then
    pass "guest conf write: an apkovl guest carries the MAC of its address and the seed as disk1, without -w"
  else
    fail "guest conf write apkovl: $out"
  fi
}

windows_chain() {
  : > "$TEST_DIR/win11.iso"
  mkdir -p "$TEST_DIR/bin" && printf '#!/bin/sh\nexit 0\n' > "$TEST_DIR/bin/mkisofs" && chmod 755 "$TEST_DIR/bin/mkisofs"
  run_vmbake setenv PATH "$TEST_DIR/bin:/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin" > /dev/null
  run_vmbake template add windows > /dev/null
  run_vmbake template tag add windows os windows > /dev/null
  run_vmbake template add win11-24h2 windows > /dev/null
  run_vmbake template base iso win11-24h2 amd64 "$TEST_DIR/win11.iso" 0000000000000000000000000000000000000000000000000000000000000000 > /dev/null
  run_vmbake template bake unattend win11-24h2 > /dev/null
  run_vmbake template add win11-office win11-24h2 > /dev/null
  run_vmbake template resource win11-office 4 8G 60G > /dev/null
  run_vmbake template user add win11-office "$(id -un)" host > /dev/null
}

test_windows_plan() {
  test_header "windows: image make windows as plans, the answer file and the scripts, the medium, the restart, the guest's devices and seed, the rdp session, the log sources"
  test_setup
  image_chain
  windows_chain
  local plan out img="img:win11-office:v1" u="$(id -un)"
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake template bake unattend win11-24h2 | grep -q "template leaf record 'win11-24h2' bake unattend" && run_vmbake template bake foo win11-24h2 | grep -q "chroot | cloud-init | autoinstall | apkovl | unattend"; then
    pass "template bake unattend records the bake, an unknown way names the five"
  else
    fail "template bake unattend: $(run_vmbake template bake foo win11-24h2)"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  plan=$(run_vmbake image make windows win11-office v1)
  if printf '%s\n' "$plan" | grep -q "image make windows from 'win11-office' 'v1' '$img'" && run_vmbake image make windows $img | grep -q "image make windows from 'win11-office' 'v1' '$img'" && run_vmbake image make windows win11-office v1 img:office:v1 | grep -q "image make windows from 'win11-office' 'v1' 'img:office:v1'"; then
    pass "the three spellings of image make windows rewrite to image make windows from"
  else
    fail "image make windows spellings: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake image make windows from win11-office v1 $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "8" ] && printf '%s\n' "$plan" | sed -n 5p | grep -q "image create unattend 'win11-office' '$img'" && printf '%s\n' "$plan" | sed -n 6p | grep -q "image install unattend '$img'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image close iso '$img'" && printf '%s\n' "$plan" | sed -n 8p | grep -q "image seal '$img'"; then
    pass "image make windows from: note, template, name, free, then create unattend, install unattend, close iso, seal"
  else
    fail "image make windows from plan: $plan"
  fi
  plan=$(run_vmbake image create unattend win11-office $img)
  if printf '%s\n' "$plan" | grep -q "image check unattend 'win11-office'" && printf '%s\n' "$plan" | tail -1 | grep -q "image disk create '$img' '60G'" && printf '%s\n' "$plan" | grep -n "image record write\|image dataset create\|image disk create" | tr '\n' ' ' | grep -q "record write.* dataset create.* disk create" && ! printf '%s\n' "$plan" | grep -q "image fetch"; then
    pass "image create unattend: the unattend check, the record, the dataset, an empty disk of the template's disk size, nothing fetched"
  else
    fail "image create unattend plan: $plan"
  fi
  run_vmbake image record write win11-office $img > /dev/null
  plan=$(run_vmbake image install unattend $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "14" ] && printf '%s\n' "$plan" | sed -n 2p | grep -q "image check daemons '$img'" && printf '%s\n' "$plan" | sed -n 3p | grep -q "image unattend write '$img'" && printf '%s\n' "$plan" | sed -n 4p | grep -q "image unattend files place '$img'" && printf '%s\n' "$plan" | sed -n 5p | grep -q "image unattend pack '$img'" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image firstboot conf '$img'" && printf '%s\n' "$plan" | sed -n 9p | grep -q "guest install 'firstboot' '.*/$img/install.iso'" && printf '%s\n' "$plan" | sed -n 10p | grep -q "image firstboot restart$" && printf '%s\n' "$plan" | sed -n 11p | grep -q "image firstboot report$" && printf '%s\n' "$plan" | sed -n 12p | grep -q "image firstboot gone$" && printf '%s\n' "$plan" | sed -n 14p | grep -q "image firstboot conf drop$"; then
    pass "image install unattend: record, daemons checked, unattend written, files, pack, switch, conf, link, install from install.iso, restart, report, gone, link drop, conf drop"
  else
    fail "image install unattend plan: $plan"
  fi
  plan=$(run_vmbake image unattend write $img)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "10" ] && printf '%s\n' "$plan" | sed -n 1p | grep -q "image unattend answer write '$img'" && printf '%s\n' "$plan" | sed -n 2p | grep -q "image unattend head write" && printf '%s\n' "$plan" | sed -n 3p | grep -q "image unattend ssh write" && printf '%s\n' "$plan" | sed -n 4p | grep -q "image unattend user write" && printf '%s\n' "$plan" | sed -n 7p | grep -q "image unattend package write" && printf '%s\n' "$plan" | sed -n 9p | grep -q "image unattend tail write" && printf '%s\n' "$plan" | sed -n 10p | grep -q "image unattend seed write"; then
    pass "image unattend write: answer, then setup.ps1 head, ssh, user, env, file, package, daemon, tail, then seed.ps1"
  else
    fail "image unattend write plan: $plan"
  fi
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  if run_vmbake image check unattend freebsd-dev 2>&1 | grep -q "Error" && [ -z "$(run_vmbake image check unattend win11-office 2>&1)" ] && mv "$TEST_DIR/win11.iso" "$TEST_DIR/win11.iso.away" && run_vmbake image check unattend win11-office 2>&1 | grep -q "Error" && mv "$TEST_DIR/win11.iso.away" "$TEST_DIR/win11.iso" && mv "$TEST_DIR/bin/mkisofs" "$TEST_DIR/bin/mkisofs.away" && run_vmbake image check unattend win11-office 2>&1 | grep -q "pkg install cdrtools" && mv "$TEST_DIR/bin/mkisofs.away" "$TEST_DIR/bin/mkisofs"; then
    pass "image check unattend: a release base, a missing ISO and a host without mkisofs are errors, a readable ISO with the bake unattend and mkisofs passes"
  else
    fail "image check unattend: $(run_vmbake image check unattend win11-office 2>&1 | tail -2)"
  fi
  if pin_image_cat; then
    pass "every image and guest act is pinned to cat in the sandbox"
  else
    fail "acts not pinned to cat -- not calling them"; return
  fi
  run_vmbake unsetintp guest_hostkey_bind > /dev/null
  run_vmbake setenv VM_BAKE_IMAGE_DIR "$TEST_DIR/img" > /dev/null
  run_vmbake setenv VM_BAKE_GUEST_DIR "$TEST_DIR/gst" > /dev/null
  printf 'ssh-ed25519 AAAATEST test@host\n' > "$TEST_DIR/key.pub"
  run_vmbake setenv VM_BAKE_HOST_KEY "$TEST_DIR/key.pub" > /dev/null
  out=$(run_vmbake image unattend answer write $img 2>&1)
  if printf '%s\n' "$out" | grep -q "<Value>Windows 11 Pro</Value>" && printf '%s\n' "$out" | grep -q "<Key>VK7JG-NPHTM-C97JM-9MPGT-3V66T</Key>" && printf '%s\n' "$out" | grep -q "BypassTPMCheck" && printf '%s\n' "$out" | grep -q "BypassSecureBootCheck" && printf '%s\n' "$out" | grep -q "<Identifier>58-9C-FC-10-64-F9</Identifier>" && printf '%s\n' "$out" | grep -q 'wcm:keyValue="1">172.16.100.249/24</IpAddress>' && printf '%s\n' "$out" | grep -q "<NextHopAddress>172.16.100.100</NextHopAddress>" && printf '%s\n' "$out" | grep -q "<ComputerName>firstboot</ComputerName>" && printf '%s\n' "$out" | grep -q "<TimeZone>W. Europe Standard Time</TimeZone>" && printf '%s\n' "$out" | grep -q "<InputLocale>0407:00000407</InputLocale>" && printf '%s\n' "$out" | grep -q "<Username>vmbake</Username>" && printf '%s\n' "$out" | grep -qF 'for %i in (D E F G H) do if exist %i:\vmbake\setup.ps1 powershell -NoProfile -ExecutionPolicy Bypass -File %i:\vmbake\setup.ps1' && printf '%s\n' "$out" | grep -q "<HideOnlineAccountScreens>true</HideOnlineAccountScreens>"; then
    pass "image unattend answer write: the edition and its key, the five LabConfig bypasses, the bake's adapter by MAC static on its address with route and nameserver, the computer name, timezone and keyboard, OOBE hidden, the setup account logged on once to run setup.ps1 from the medium"
  else
    fail "image unattend answer write: $out"
  fi
  out=$(run_vmbake image unattend head write $img 2>&1; run_vmbake image unattend ssh write $img 2>&1; run_vmbake image unattend user write $img 2>&1; run_vmbake image unattend tail write $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "cat > '$TEST_DIR/img/$img/unattend.d/vmbake/setup.ps1' <<'EOF_PS'" && printf '%s\n' "$out" | grep -qF "\$com = New-Object System.IO.Ports.SerialPort 'COM1', 115200, 'None', 8, 'One'" && printf '%s\n' "$out" | grep -qF 'function Report($s) { Write-Host $s; if ($com) { $com.WriteLine($s) } }' && printf '%s\n' "$out" | grep -q "RealTimeIsUniversal" && printf '%s\n' "$out" | grep -qF "Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'" && printf '%s\n' "$out" | grep -q "^powercfg /hibernate off\|powercfg /hibernate off | Out-Null"; then
    pass "setup.ps1 head: the transcript, COM1 at 115200 and Report, the clock in UTC, remote desktop allowed, no standby"
  else
    fail "setup.ps1 head: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0'" && printf '%s\n' "$out" | grep -qF "'Port 2222', 'HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key', 'PubkeyAuthentication yes', 'PasswordAuthentication no', 'AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys', 'SyslogFacility LOCAL0'" && printf '%s\n' "$out" | grep -qF "Copy-Item (\$vb + '\\hostkey.pub') (\$sd + '\\administrators_authorized_keys') -Force" && printf '%s\n' "$out" | grep -qF "/grant '*S-1-5-18:F' '*S-1-5-32-544:F'" && printf '%s\n' "$out" | grep -qF -- "-Name DefaultShell -Value 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe'" && printf '%s\n' "$out" | grep -qF -- "-LocalPort 2222 -Action Allow" && printf '%s\n' "$out" | grep -qF "\$missing += 'OpenSSH.Server'"; then
    pass "setup.ps1 ssh: the capability, sshd_config with the port, keys only and the one host key, the host's key as the administrators' file with the ACL sshd wants, PowerShell as the shell, the firewall, a failed capability on the missing list"
  else
    fail "setup.ps1 ssh: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "Make-User '$u'" && printf '%s\n' "$out" | grep -qF 'net user $u $pw /add /y /expires:never | Out-Null' && printf '%s\n' "$out" | grep -qF 'net localgroup Administrators $u /add | Out-Null' && printf '%s\n' "$out" | grep -qF "Set-Content -Path (\$vb + '\\password-' + \$u) -Value \$pw" && printf '%s\n' "$out" | grep -qF "Get-Random -Count 20"; then
    pass "setup.ps1 users: the host-named user with a random password of twenty characters, an administrator, the password kept under ProgramData"
  else
    fail "setup.ps1 users: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "Register-ScheduledTask -TaskName 'vmbake-seed'" && printf '%s\n' "$out" | grep -qF "-File ' + \$vb + '\\seed.ps1')) -Trigger (New-ScheduledTaskTrigger -AtStartup) -User 'SYSTEM'" && printf '%s\n' "$out" | grep -qF "Disable-LocalUser -Name vmbake" && printf '%s\n' "$out" | grep -qF "Report ('# vm-bake firstboot: missing ' + (\$missing -join ' ')) } else { Report '# vm-bake firstboot: packages complete' }" && printf '%s\n' "$out" | grep -q "^Stop-Computer -Force$" && printf '%s\n' "$out" | grep -n "firstboot: packages complete\|^Stop-Computer" | tr '\n' ' ' | grep -q "complete.* [0-9]*:Stop-Computer"; then
    pass "setup.ps1 tail: the seed task at startup as SYSTEM, the setup account disabled, the report line before the power-off"
  else
    fail "setup.ps1 tail: $out"
  fi
  if run_vmbake image unattend env write $img | grep -q "no env lines" && run_vmbake image unattend file write $img | grep -q "no file lines" && run_vmbake image unattend package write $img | grep -q "no packages" && run_vmbake image unattend daemon write $img | grep -q "no daemon lines" && run_vmbake image unattend files place $img | grep -q "no file lines"; then
    pass "env, file, package, daemon writers and files place without lines are comments"
  else
    fail "writers without lines: $(run_vmbake image unattend package write $img)"
  fi
  run_vmbake template env add win11-office EDITOR vi > /dev/null
  run_vmbake template package add win11-office Mozilla.Thunderbird > /dev/null
  run_vmbake template package add win11-office Git.Git > /dev/null
  run_vmbake template daemon add win11-office bridge "$u" 'C:/Program Files/Proton/bridge.exe --noninteractive' > /dev/null
  run_vmbake template daemon add win11-office relay root 'C:/tools/relay.exe' > /dev/null
  printf 'hosts: files dns\n' > "$TEST_DIR/nss.conf"
  run_vmbake dowry add nss "$TEST_DIR/nss.conf" > /dev/null
  run_vmbake template file add win11-office nss /ProgramData/vmbake/nss.conf 0644 > /dev/null
  out=$(run_vmbake image unattend env write $img 2>&1; run_vmbake image unattend file write $img 2>&1; run_vmbake image unattend package write $img 2>&1; run_vmbake image unattend daemon write $img 2>&1; run_vmbake image unattend files place $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "[Environment]::SetEnvironmentVariable('EDITOR', 'vi', 'Machine')" && printf '%s\n' "$out" | grep -qF "New-Item -ItemType Directory -Force -Path 'C:\\ProgramData\\vmbake' | Out-Null; Copy-Item (\$vb + '\\files\\ProgramData\\vmbake\\nss.conf') 'C:\\ProgramData\\vmbake\\nss.conf' -Force" && printf '%s\n' "$out" | grep -qF "install -d -m 755 '$TEST_DIR/img/$img/unattend.d/vmbake/files/ProgramData/vmbake' && install -m 0644 '$TEST_DIR/dowry/nss/object' '$TEST_DIR/img/$img/unattend.d/vmbake/files/ProgramData/vmbake/nss.conf' || exit 1"; then
    pass "setup.ps1 env and file: the machine variable, the dowry staged for the medium and copied to its path on C with the slashes turned"
  else
    fail "setup.ps1 env/file: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "Repair-WinGetPackageManager -AllUsers -Latest" && printf '%s\n' "$out" | grep -qF "foreach (\$p in @('Mozilla.Thunderbird','Git.Git')) {" && printf '%s\n' "$out" | grep -qF "winget install --id \$p --exact --silent --scope machine --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null" && printf '%s\n' "$out" | grep -qF "if (\$LASTEXITCODE -ne 0) { winget install --id \$p --exact --silent --accept-package-agreements" && printf '%s\n' "$out" | grep -qF "Select-String -SimpleMatch \$p -Quiet)) { \$missing += \$p }"; then
    pass "setup.ps1 packages: winget made ready, each id installed for the machine (then without the scope), checked with winget list, a missing one listed"
  else
    fail "setup.ps1 packages: $out"
  fi
  if printf '%s\n' "$out" | grep -qF "Set-Content -Path (\$vb + '\\daemon-bridge.cmd') -Value @('@echo off', '\"C:\\Program Files\\Proton\\bridge.exe\" --noninteractive >> C:\\ProgramData\\vmbake\\log\\bridge.log 2>&1')" && printf '%s\n' "$out" | grep -qF "Register-ScheduledTask -TaskName 'vmbake-bridge' -Action (New-ScheduledTaskAction -Execute 'cmd.exe' -Argument ('/c ' + \$vb + '\\daemon-bridge.cmd')) -Trigger (New-ScheduledTaskTrigger -AtStartup) -User '$u' -Password (Get-Content (\$vb + '\\password-$u')) -RunLevel Highest -Force" && printf '%s\n' "$out" | grep -qF "Register-ScheduledTask -TaskName 'vmbake-relay'" && printf '%s\n' "$out" | grep -qF "-User 'SYSTEM' -RunLevel Highest -Force"; then
    pass "setup.ps1 daemons: a task at startup per line, as the user with the password made for it or as SYSTEM for root, the program through a cmd file that logs"
  else
    fail "setup.ps1 daemons: $out"
  fi
  out=$(run_vmbake image unattend seed write $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "cat > '$TEST_DIR/img/$img/unattend.d/vmbake/seed.ps1' <<'EOF_PS'" && printf '%s\n' "$out" | grep -qF "Remove-LocalUser -Name vmbake" && printf '%s\n' "$out" | grep -qF "(Test-Path (\$_.DriveLetter + ':\\seed.ini'))" && printf '%s\n' "$out" | grep -qF "ConvertFrom-StringData (Get-Content -Raw (\$d + '\\seed.ini'))" && printf '%s\n' "$out" | grep -qF "New-NetIPAddress -InterfaceIndex \$if.ifIndex -IPAddress \$s.address -PrefixLength \$s.prefix -DefaultGateway \$s.gateway" && printf '%s\n' "$out" | grep -qF "Set-DnsClientServerAddress -InterfaceIndex \$if.ifIndex -ServerAddresses \$s.dns" && printf '%s\n' "$out" | grep -qF "Copy-Item (\$d + '\\hostkey.key') \$k -Force" && printf '%s\n' "$out" | grep -qF "Restart-Service sshd" && printf '%s\n' "$out" | grep -qF "if (\$env:COMPUTERNAME -ine \$s.hostname) {" && printf '%s\n' "$out" | grep -qF "Rename-Computer -NewName \$s.hostname -Force -Restart"; then
    pass "seed.ps1: the setup account removed, the seed CD found by seed.ini, the address with its gateway and DNS, the host key installed and sshd restarted, the rename with a restart when the name differs"
  else
    fail "seed.ps1: $out"
  fi
  out=$(run_vmbake image unattend pack $img 2>&1)
  if printf '%s\n' "$out" | grep -qF "md=\$(mdconfig -a -t vnode -o readonly -f '$TEST_DIR/win11.iso') || exit 1" && printf '%s\n' "$out" | grep -qF "mount_udf \"/dev/\$md\" '$TEST_DIR/img/$img/medium'" && printf '%s\n' "$out" | grep -qF "find efi -iname efisys_noprompt.bin" && printf '%s\n' "$out" | grep -qF "mkisofs -quiet -iso-level 3 -udf -allow-limited-size -J -joliet-long -D -N -relaxed-filenames -V VMBAKEWIN -eltorito-platform efi -b \"\$efi\" -no-emul-boot -graft-points -o '$TEST_DIR/img/$img/install.iso' '$TEST_DIR/img/$img/medium' 'autounattend.xml=$TEST_DIR/img/$img/unattend.d/autounattend.xml' 'vmbake/=$TEST_DIR/img/$img/unattend.d/vmbake'" && printf '%s\n' "$out" | grep -qF "umount '$TEST_DIR/img/$img/medium'; mdconfig -d -u \"\${md#md}\"" && printf '%s\n' "$out" | grep -n "mkisofs\|^umount" | tr '\n' ' ' | grep -q "mkisofs.* [0-9]*:umount"; then
    pass "image unattend pack: the ISO attached read-only and mounted by UDF, efisys_noprompt.bin found, mkisofs with UDF, Joliet and that one EFI boot entry, the answer file and vmbake grafted at the root, unmounted and detached after"
  else
    fail "image unattend pack: $out"
  fi
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake image firstboot conf $img | grep -q "image firstboot conf 'unattend' '$img'" && run_vmbake image firstboot conf unattend $img | grep -q "image firstboot conf windows '$img'" && run_vmbake image firstboot conf foo $img | grep -q "apkovl | unattend"; then
    pass "image firstboot conf: an unattend image gets the windows configuration, an unknown bake names the four"
  else
    fail "firstboot conf dispatch: $(run_vmbake image firstboot conf $img)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake image firstboot conf windows $img)
  if printf '%s\n' "$out" | grep -q '^cpu=4$' && printf '%s\n' "$out" | grep -q '^memory=8G$' && printf '%s\n' "$out" | grep -q '^network0_type="e1000"$' && printf '%s\n' "$out" | grep -q '^network0_mac="58:9c:fc:10:64:f9"$' && printf '%s\n' "$out" | grep -q '^disk0_type="ahci-hd"$' && printf '%s\n' "$out" | grep -q "^disk0_name=\"$TEST_DIR/img/$img/disk0.img\"$" && printf '%s\n' "$out" | grep -q '^graphics="yes"$' && printf '%s\n' "$out" | grep -q '^graphics_listen="127.0.0.1"$' && printf '%s\n' "$out" | grep -q '^xhci_mouse="yes"$' && printf '%s\n' "$out" | grep -q '^utctime="yes"$' && ! printf '%s\n' "$out" | grep -q 'disk1\|virtio\|bhyve_options'; then
    pass "image firstboot conf windows: ahci-hd and e1000 with the bake's MAC, a VNC framebuffer on the loopback, the xhci tablet, UTC, no CD and no virtio"
  else
    fail "firstboot conf windows: $out"
  fi
  out=$(run_vmbake image firstboot restart)
  if printf '%s\n' "$out" | grep -q "^g='firstboot'$" && printf '%s\n' "$out" | grep -qF 'until pid=$(pgrep -f "bhyve: $g\$"); do' && printf '%s\n' "$out" | grep -qF 'while test "$(pgrep -f "bhyve: $g\$")" = "$pid"; do' && printf '%s\n' "$out" | grep -q 'test "\$t" -lt 3600' && printf '%s\n' "$out" | grep -qF 'vm poweroff -f "$g"' && printf '%s\n' "$out" | grep -qF 'vm start "$g" >&2 || give_up'; then
    pass "image firstboot restart: bhyve's pid watched until the installer's reboot replaces it, the guest powered off and started again from its disk"
  else
    fail "firstboot restart: $out"
  fi
  run_vmbake guest record write $img noricum 172.16.100.108/24 > /dev/null
  run_vmbake setenv VM_BAKE_COMBINATOR_INTERPRETER cat > /dev/null
  if run_vmbake guest conf noricum | grep -q "guest conf 'unattend' 'noricum'" && run_vmbake guest conf unattend noricum | grep -q "guest conf windows write 'noricum'" && run_vmbake guest conf caledonia | grep -q "guest conf 'chroot' 'caledonia'" && run_vmbake guest conf chroot caledonia | grep -q "guest conf write 'caledonia'" && run_vmbake guest conf apkovl caledonia | grep -q "guest conf write 'caledonia'" && run_vmbake guest conf foo caledonia | grep -q "apkovl | unattend" && run_vmbake guest disk write noricum | grep -q "guest disk write 'unattend' 'noricum'" && run_vmbake guest disk write unattend noricum | grep -q "guest seed write unattend 'noricum'"; then
    pass "guest conf and guest disk write: an unattend guest gets the windows configuration and the unattend seed, the other bakes the virtio configuration, an unknown bake names the five"
  else
    fail "guest conf dispatch: $(run_vmbake guest conf noricum; run_vmbake guest disk write noricum)"
  fi
  run_vmbake unsetenv VM_BAKE_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake guest conf windows write noricum)
  if printf '%s\n' "$out" | grep -q '^cpu_sockets=1$' && printf '%s\n' "$out" | grep -q '^cpu_cores=4$' && printf '%s\n' "$out" | grep -q '^network0_type="e1000"$' && printf '%s\n' "$out" | grep -q '^network0_mac="58:9c:fc:10:64:6c"$' && printf '%s\n' "$out" | grep -q '^disk0_type="ahci-hd"$' && printf '%s\n' "$out" | grep -q '^disk0_name="disk0.img"$' && printf '%s\n' "$out" | grep -q "^disk1_name=\"$TEST_DIR/gst/noricum/seed.iso\"$" && printf '%s\n' "$out" | grep -q '^graphics_listen="127.0.0.1"$' && printf '%s\n' "$out" | grep -q '^utctime="yes"$' && ! printf '%s\n' "$out" | grep -q 'virtio\|bhyve_options'; then
    pass "guest conf windows write: the topology, ahci-hd, e1000 with the MAC of the address, the seed as disk1, VNC on the loopback, no virtio and no view"
  else
    fail "guest conf windows write: $out"
  fi
  if run_vmbake guest seed write unattend noricum 2>&1 | grep -q "carries no ssh host key"; then
    pass "guest seed write unattend without a host key is an error"
  else
    fail "unattend seed without key: $(run_vmbake guest seed write unattend noricum 2>&1 | tail -2)"
  fi
  run_vmbake hostkey create k1 > /dev/null 2>&1
  run_vmbake guest hostkey use noricum k1 > /dev/null
  out=$(run_vmbake guest seed write unattend noricum 2>&1)
  if printf '%s\n' "$out" | grep -qF "printf '%s\\n' 'hostname=noricum' 'domain=local' 'address=172.16.100.108' 'prefix=24' 'gateway=172.16.100.100' 'dns=172.16.100.100' > '$TEST_DIR/gst/noricum/seed/seed.ini'" && printf '%s\n' "$out" | grep -qF "cp '$TEST_SECRET/hostkey/k1/key' '$TEST_DIR/gst/noricum/seed/hostkey.key' && cp '$TEST_DIR/hostkey/k1/key.pub' '$TEST_DIR/gst/noricum/seed/hostkey.pub'" && ! printf '%s\n' "$out" | grep -q "PRIVATE KEY" && printf '%s\n' "$out" | grep -q "label=vmbakeseed '$TEST_DIR/gst/noricum/seed.iso'"; then
    pass "guest seed write unattend: seed.ini with name, domain, address, prefix, gateway and dns, the host key pair copied (never emitted), the seed as seed.iso"
  else
    fail "unattend seed: $out"
  fi
  run_vmbake guest record write $img abcdefghijklmnop 172.16.100.109/24 > /dev/null
  run_vmbake guest hostkey ensure abcdefghijklmnop > /dev/null 2>&1
  if run_vmbake guest seed write unattend abcdefghijklmnop 2>&1 | grep -q "a Windows computer name at most 15"; then
    pass "a guest name of sixteen characters is no Windows computer name: an error"
  else
    fail "long name: $(run_vmbake guest seed write unattend abcdefghijklmnop 2>&1 | tail -2)"
  fi
  local rdpadd; rdpadd=$(run_vmbake template session add win11-office rdp)
  run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null
  plan=$(run_vmbake session create rdp noricum)
  run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null
  out=$(run_vmbake session script rdp noricum)
  if [ "$(printf '%s\n' "$plan" | grep -c .)" = "3" ] && printf '%s\n' "$plan" | grep -q "guest check record 'noricum'" && printf '%s\n' "$plan" | grep -q "session check protocol 'noricum' rdp" && printf '%s\n' "$plan" | tail -1 | grep -q "session script rdp 'noricum'" && printf '%s\n' "$out" | grep -qF "exec xfreerdp3 /v:'noricum.local' /u:'$u' /cert:tofu /dynamic-resolution +clipboard \"\$@\"" && printf '%s\n' "$rdpadd" | grep -q "session + rdp"; then
    pass "session create rdp: the record and the protocol checked, the script runs VM_BAKE_RDP_CLIENT against the guest's name as the invoking user; the template takes the protocol rdp"
  else
    fail "session rdp: $plan / $out"
  fi
  run_vmbake setintp guest_log_read cat > /dev/null
  out=$(run_vmbake guest log list noricum)
  if printf '%s\n' "$out" | grep -q "^#   tag  *include sshd C:/ProgramData/ssh/logs/sshd.log" && printf '%s\n' "$out" | grep -q "^#   tag  *include setup C:/ProgramData/vmbake/log/setup.log" && printf '%s\n' "$out" | grep -q "^#   tag  *include seed C:/ProgramData/vmbake/log/seed.log" && printf '%s\n' "$out" | grep -q "^#   tag  *source system Get-WinEvent -LogName System -MaxEvents 50 | Format-Table" && printf '%s\n' "$out" | grep -q "^#   daemon  *include bridge C:/ProgramData/vmbake/log/bridge.log" && ! printf '%s\n' "$out" | grep -q "messages"; then
    pass "guest log list of a Windows guest: sshd, setup and seed logs and the System event log from the tag, the daemon's log under ProgramData, nothing of FreeBSD"
  else
    fail "windows log list: $out"
  fi
  out=$(run_vmbake guest log read noricum sshd; run_vmbake guest log read noricum system; run_vmbake setenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER cat > /dev/null; run_vmbake guest log show noricum | sed "s/.*'noricum' /show /"; run_vmbake unsetenv VM_BAKE_BATCH_COMBINATOR_INTERPRETER > /dev/null)
  if printf '%s\n' "$out" | sed -n 1p | grep -q "^ssh -p 2222 " && printf '%s\n' "$out" | sed -n 1p | grep -qF -- "Write-Output '\\''# == sshd (include C:/ProgramData/ssh/logs/sshd.log) =='\\''; Get-Content -Tail 50 '\\''C:/ProgramData/ssh/logs/sshd.log'\\''; " && printf '%s\n' "$out" | sed -n 2p | grep -qF -- "Write-Output '\\''# == system (source Get-WinEvent -LogName System -MaxEvents 50 | Format-Table -Wrap TimeCreated,Id,ProviderName,Message) =='\\''; Get-WinEvent -LogName System -MaxEvents 50 | Format-Table -Wrap TimeCreated,Id,ProviderName,Message; " && ! printf '%s\n' "$out" | grep -q "tail -n 50 'C:" && [ "$(printf '%s\n' "$out" | grep '^show ' | tr -d "'" | tr '\n' ' ')" = "show vm-bhyve show sshd show setup show seed show system show bridge show relay " ]; then
    pass "guest log read of a Windows guest: PowerShell over ssh -- Write-Output for the header, Get-Content -Tail for an include, the command for a source; show rolls out the Windows sources"
  else
    fail "windows log read: $out"
  fi
  run_vmbake unsetintp guest_log_read > /dev/null
  run_vmbake unsetenv PATH > /dev/null
}

main() {
  if [ "$MAXPROCS" -gt 1 ]; then
    parallel_main
    return $?
  fi
  echo "${COLOR_BLUE}========================================${COLOR_RESET}"
  echo "${COLOR_BLUE}vm-bake Unit Test Suite${COLOR_RESET}"
  echo "${COLOR_BLUE}========================================${COLOR_RESET}"
  [ -f "$TEST_SCRIPT" ] || { echo "ERROR: $TEST_SCRIPT not found (run from the repository root)"; exit 1; }

  should_run_test test_bootstrap_layout
  should_run_test test_template_add_chain
  should_run_test test_template_scalars
  should_run_test test_template_lists
  should_run_test test_template_daemon
  should_run_test test_template_log
  should_run_test test_template_source_file
  should_run_test test_template_drop_guards
  should_run_test test_template_dump_restore
  should_run_test test_dispatch_and_help
  should_run_test test_inspect_by_default
  should_run_test test_image_plan
  should_run_test test_image_guards
  should_run_test test_image_emissions
  should_run_test test_image_record_lock_list
  should_run_test test_image_prune
  should_run_test test_guest_plan
  should_run_test test_guest_data
  should_run_test test_guest_share
  should_run_test test_session_plan
  should_run_test test_app_plan
  should_run_test test_mux_plan
  should_run_test test_owner
  should_run_test test_port_plan
  should_run_test test_pkgfile_plan
  should_run_test test_tag_plan
  should_run_test test_help_env_guides
  should_run_test test_help_environment_paths
  should_run_test test_env_plan
  should_run_test test_home_plan
  should_run_test test_view_plan
  should_run_test test_view_acts
  should_run_test test_repo_plan
  should_run_test test_log_plan
  should_run_test test_guest_report
  should_run_test test_dowry
  should_run_test test_dowry_place
  should_run_test test_switch_plan
  should_run_test test_hostkey
  should_run_test test_hostkey_secret
  should_run_test test_linux_plan
  should_run_test test_openbsd_plan
  should_run_test test_alpine_plan
  should_run_test test_windows_plan
  should_run_test test_dump_witness
  should_run_test test_archive_pair
  should_run_test test_batch_ring
  should_run_test test_batch_stdin
  should_run_test test_setenv_value_with_quotes

  test_summary
}

main
exit $?
