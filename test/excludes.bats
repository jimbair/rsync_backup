#!/usr/bin/env bats
# Checks on rsync_excludes.txt, plus runs of the real rsync against a fake
# root filesystem to make sure the patterns do what they look like they do

load test_helper

setup() {
  common_setup
}

# The patterns in rsync_excludes.txt, without blank lines or comments
patterns() {
  grep -vE '^[[:space:]]*([#;]|$)' "${REPO_DIR}/rsync_excludes.txt"
}

# A path the pattern should exclude: '/usr/src/linux*' -> '/usr/src/linuxx'
example_path() {
  echo "${1//\*/x}"
}

# Swaps the rsync stand-in for the real thing. The ssh stand-in then runs the
# remote end of each rsync locally, serving $MOCK_ROOT as the host's /.
use_real_rsync() {
  rm "${MOCK_BIN}/rsync"
  if ! rsync --version 2>/dev/null | head -n 1 | grep -qE '^rsync +version [3-9]'; then
    # In CI, don't let these tests quietly stop running
    [[ -z "${CI:-}" ]] || flunk "the real rsync tests need rsync 3 or newer"
    skip "needs rsync 3 or newer, not $(rsync --version 2>&1 | head -n 1)"
  fi
  export MOCK_ROOT="${BATS_TEST_TMPDIR}/root"
  mkdir -p "${MOCK_ROOT}"
  ssh_config 'Host web'
  mock_host web 0
}

#
# The excludes file itself
#

@test "excludes are anchored to the root of the host" {
  local unanchored
  unanchored=$(patterns | grep -v '^/' || true)
  [[ -z "${unanchored}" ]] || flunk "these match at any depth; start them with /: ${unanchored}"
}

@test "excludes have no trailing whitespace or carriage returns" {
  local bad
  bad=$(grep -nE '[[:space:]]$' "${REPO_DIR}/rsync_excludes.txt" || true)
  [[ -z "${bad}" ]] || flunk "rsync would treat it as part of the pattern: ${bad}"
}

@test "excludes aren't listed twice" {
  local repeated
  repeated=$(patterns | sort | uniq -d)
  [[ -z "${repeated}" ]] || flunk "listed more than once: ${repeated}"
}

@test "virtual filesystems are excluded" {
  local fs
  for fs in /dev /proc /sys /run; do
    patterns | grep -qxF "${fs}/*" || flunk "${fs}/* must be excluded"
  done
}

#
# The real rsync
#

@test "real rsync: skips everything in rsync_excludes.txt" {
  use_real_rsync
  local pattern path dest="${RSYNC_BACKUP_DIR}/web"

  # Something on the host for each pattern to exclude
  while IFS= read -r pattern; do
    path="${MOCK_ROOT}$(example_path "${pattern}")"
    mkdir -p "$(dirname "${path}")"
    echo 'excluded' > "${path}"
  done < <(patterns)

  # And some things we do want
  mkdir -p "${MOCK_ROOT}/etc" "${MOCK_ROOT}/home/jim" "${MOCK_ROOT}/root/.cache"
  echo 'web' > "${MOCK_ROOT}/etc/hostname"
  echo 'notes' > "${MOCK_ROOT}/home/jim/notes.txt"
  echo 'cache' > "${MOCK_ROOT}/root/.cache/kept"  # only jim's cache is excluded

  run_backup
  assert_status 0
  assert_file "${dest}/etc/hostname"
  assert_file "${dest}/home/jim/notes.txt"
  assert_file "${dest}/root/.cache/kept"

  while IFS= read -r pattern; do
    path=$(example_path "${pattern}")
    assert_no_file "${dest}${path}"
    # '/dir/*' keeps the directory itself, so a restore gets it back
    if [[ "${pattern}" == */\* ]]; then
      assert_dir "${dest}${path%/*}"
    fi
  done < <(patterns)
}

@test "real rsync: prunes old backups of things now excluded or deleted" {
  use_real_rsync
  local dest="${RSYNC_BACKUP_DIR}/web"
  mkdir -p "${MOCK_ROOT}/etc" "${MOCK_ROOT}/tmp"
  echo 'web' > "${MOCK_ROOT}/etc/hostname"
  echo 'new' > "${MOCK_ROOT}/tmp/scratch"

  # An older backup, from before old.conf was deleted on the host
  mkdir -p "${dest}/etc" "${dest}/tmp"
  echo 'old' > "${dest}/etc/old.conf"
  echo 'old' > "${dest}/tmp/scratch"

  run_backup
  assert_status 0
  assert_file "${dest}/etc/hostname"
  assert_no_file "${dest}/etc/old.conf"  # it's a mirror, not an archive
  assert_no_file "${dest}/tmp/scratch"   # --delete-excluded
  assert_dir "${dest}/tmp"
}
