# Shared setup for the tests. Each test gets its own HOME, backup directory
# and working directory under $BATS_TEST_TMPDIR, with ssh and rsync swapped
# for the stand-ins in test/mocks.
#
# Set TEST_BASH=/path/to/bash to run rsync_backup.sh with a particular bash.

REPO_DIR=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
SCRIPT="${REPO_DIR}/rsync_backup.sh"

common_setup() {
  export HOME="${BATS_TEST_TMPDIR}/home"
  export RSYNC_BACKUP_DIR="${BATS_TEST_TMPDIR}/backups"
  export RSYNC_BACKUP_INTERMITTENT='desk lenovo xps'
  export RSYNC_BACKUP_SKIP='let'
  export MOCK_DIR="${BATS_TEST_TMPDIR}/mock"
  unset MOCK_ROOT
  WORK_DIR="${BATS_TEST_TMPDIR}/work"
  MOCK_BIN="${BATS_TEST_TMPDIR}/bin"

  mkdir -p "${HOME}/.ssh" "${RSYNC_BACKUP_DIR}" "${MOCK_DIR}/hosts" "${WORK_DIR}" "${MOCK_BIN}"
  touch "${MOCK_DIR}/ssh.log" "${MOCK_DIR}/rsync.log" "${MOCK_DIR}/backed_up"
  ln -s "${BATS_TEST_DIRNAME}/mocks/ssh" "${BATS_TEST_DIRNAME}/mocks/rsync" "${MOCK_BIN}/"
  export PATH="${MOCK_BIN}:${PATH}"
}

# Writes ~/.ssh/config, one line per argument
ssh_config() {
  printf '%s\n' "$@" > "${HOME}/.ssh/config"
}

# mock_host HOST SSH_EXIT [USER] [RSYNC_EXIT]
# Sets how HOST behaves. Hosts that are never mocked act like they're offline.
mock_host() {
  echo "$2 ${3:-root} ${4:-0}" > "${MOCK_DIR}/hosts/$1"
}

# Runs rsync_backup.sh from somewhere other than the repo, leaving its exit
# status and output in $status and $output
run_backup() {
  cd "${WORK_DIR}" || return 1
  run ${TEST_BASH:+"${TEST_BASH}"} "${SCRIPT}" "$@"
}

# Fails the test, showing the script's output (if it ran) for context
flunk() {
  echo "$*"
  if [[ -n "${status:-}" ]]; then
    echo "--- rsync_backup.sh exited with ${status}; its output was:"
    echo "${output}"
  fi
  return 1
}

assert_status() {
  [[ "${status}" -eq "$1" ]] || flunk "expected exit status $1, got ${status}"
}

assert_output_contains() {
  [[ "${output}" == *"$1"* ]] || flunk "expected the output to contain: $1"
}

refute_output_contains() {
  [[ "${output}" != *"$1"* ]] || flunk "expected the output not to contain: $1"
}

# Checks the hosts rsync ran for, in order
assert_backed_up() {
  local expected actual
  expected=$(printf '%s\n' "$@")
  actual=$(cat "${MOCK_DIR}/backed_up")
  [[ "${actual}" == "${expected}" ]] ||
    flunk "expected backups of: $*; got: $(tr '\n' ' ' < "${MOCK_DIR}/backed_up")"
}

assert_nothing_backed_up() {
  [[ ! -s "${MOCK_DIR}/backed_up" ]] ||
    flunk "expected no backups; got: $(tr '\n' ' ' < "${MOCK_DIR}/backed_up")"
}

# Checks the arguments of the (only) rsync run
assert_rsync_args() {
  local actual
  actual=$(cat "${MOCK_DIR}/rsync.log")
  [[ "${actual}" == "rsync $1" ]] || flunk "expected: rsync $1"$'\n'"got:      ${actual}"
}

# Checks that the script never even tried to ssh to these hosts
refute_contacted() {
  local host
  for host in "$@"; do
    if cut -d ' ' -f 1 "${MOCK_DIR}/ssh.log" | grep -qxF -- "${host}"; then
      flunk "expected no ssh to ${host}"
    fi
  done
}

assert_no_ssh() {
  [[ ! -s "${MOCK_DIR}/ssh.log" ]] || flunk "expected no ssh, got: $(cat "${MOCK_DIR}/ssh.log")"
}

assert_file() {
  [[ -f "$1" ]] || flunk "expected a file at $1"
}

assert_dir() {
  [[ -d "$1" ]] || flunk "expected a directory at $1"
}

assert_no_file() {
  [[ ! -e "$1" ]] || flunk "expected nothing at $1"
}
