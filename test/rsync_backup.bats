#!/usr/bin/env bats
# Tests for rsync_backup.sh, with ssh and rsync swapped for test/mocks
#
# bats runs each test in its own subshell, so tests can change variables freely
# shellcheck disable=SC2030,SC2031

load test_helper

setup() {
  common_setup
}

#
# Validation
#

@test "fails without the backup destination" {
  export RSYNC_BACKUP_DIR="${BATS_TEST_TMPDIR}/missing"
  ssh_config 'Host web'
  run_backup
  assert_status 1
  assert_output_contains 'Backup destination is missing'
  assert_no_ssh
}

@test "fails without an ssh config" {
  run_backup
  assert_status 1
  assert_output_contains 'SSH config is missing'
  assert_no_ssh
}

@test "fails without rsync_excludes.txt" {
  # A copy of the script without its excludes, run from a directory without them
  mkdir "${BATS_TEST_TMPDIR}/copy"
  cp "${SCRIPT}" "${BATS_TEST_TMPDIR}/copy/"
  SCRIPT="${BATS_TEST_TMPDIR}/copy/rsync_backup.sh"
  ssh_config 'Host web'
  mock_host web 0
  run_backup
  assert_status 1
  assert_output_contains 'rsync_excludes.txt is missing'
  assert_nothing_backed_up
}

@test "rejects more than one argument" {
  ssh_config 'Host web' 'Host db'
  run_backup web db
  assert_status 1
  assert_output_contains 'Too many arguments'
  assert_output_contains 'Usage:'
  assert_no_ssh
}

@test "--help prints usage" {
  run_backup --help
  assert_status 0
  assert_output_contains 'Usage: rsync_backup.sh [SERVER]'
}

@test "rejects unknown options instead of handing them to ssh" {
  ssh_config 'Host web'
  run_backup -v
  assert_status 1
  assert_output_contains 'Unknown option: -v'
  assert_no_ssh
}

#
# Finding hosts in the ssh config
#

@test "backs up every host in the ssh config" {
  ssh_config 'host web' '  hostname 192.0.2.10' 'host db' '  hostname 192.0.2.11'
  mock_host web 0
  mock_host db 0
  run_backup
  assert_status 0
  assert_backed_up web db
  assert_output_contains 'Backup Failures: 0'
}

@test "matches the Host keyword in any case, like ssh does" {
  ssh_config 'Host web' 'HOST db' 'host mail' '  Host indented'
  mock_host web 0
  mock_host db 0
  mock_host mail 0
  mock_host indented 0
  run_backup
  assert_status 0
  assert_backed_up web db mail indented
}

@test "wildcard Host patterns aren't hosts, and don't glob into file names" {
  ssh_config 'Host *' '  ServerAliveInterval 60' 'Host *.lan' 'Host db?' 'Host !bastion' 'Host web'
  mock_host web 0
  # Files an unquoted 'Host *' would glob into "hosts"
  touch "${WORK_DIR}/notes.txt" "${WORK_DIR}/todo.txt"
  run_backup
  assert_status 0
  assert_backed_up web
  refute_contacted notes.txt todo.txt '*' '*.lan' 'db?' '!bastion'
}

@test "comments and other Host options aren't hosts" {
  ssh_config '# Host old' '#Host older' 'Host web' '  HostName 192.0.2.10' '  HostKeyAlias web.example.com'
  mock_host web 0
  run_backup
  assert_status 0
  assert_backed_up web
}

@test "uses the first name on a Host line" {
  ssh_config 'Host web web.example.com'
  mock_host web 0
  run_backup
  assert_status 0
  assert_backed_up web
}

@test "backs up a host listed twice only once" {
  ssh_config 'Host web' '  User root' 'Host db' 'Host web' '  Port 2222'
  mock_host web 0
  mock_host db 0
  run_backup
  assert_status 0
  assert_backed_up web db
}

@test "backs up just the host given on the command line" {
  ssh_config 'Host web' 'Host db'
  mock_host web 0
  mock_host db 0
  run_backup db
  assert_status 0
  assert_backed_up db
  refute_contacted web
}

#
# Running rsync
#

@test "runs rsync with the excludes next to the script, from any directory" {
  ssh_config 'Host web'
  mock_host web 0
  run_backup
  assert_status 0
  assert_rsync_args "-ave ssh --no-perms --no-owner --no-group --delete-excluded --exclude-from ${REPO_DIR}/rsync_excludes.txt web:/ ${RSYNC_BACKUP_DIR}/web"
  assert_dir "${RSYNC_BACKUP_DIR}/web"
}

@test "falls back to rsync_excludes.txt in the current directory" {
  mkdir "${BATS_TEST_TMPDIR}/copy"
  cp "${SCRIPT}" "${BATS_TEST_TMPDIR}/copy/"
  SCRIPT="${BATS_TEST_TMPDIR}/copy/rsync_backup.sh"
  cp "${REPO_DIR}/rsync_excludes.txt" "${WORK_DIR}/"
  ssh_config 'Host web'
  mock_host web 0
  run_backup
  assert_status 0
  assert_rsync_args "-ave ssh --no-perms --no-owner --no-group --delete-excluded --exclude-from ${WORK_DIR}/rsync_excludes.txt web:/ ${RSYNC_BACKUP_DIR}/web"
}

#
# Skipped and intermittent hosts
#

@test "skips hosts in the skip list" {
  ssh_config 'Host let' 'Host web'
  mock_host let 0
  mock_host web 0
  run_backup
  assert_status 0
  assert_backed_up web
  refute_contacted let
  assert_output_contains 'Skipping let'
}

@test "skips a host in the skip list when it's named on the command line" {
  ssh_config 'Host let'
  mock_host let 0
  run_backup let
  assert_status 0
  assert_nothing_backed_up
  refute_output_contains 'only meaningful in a'
}

@test "an offline intermittent host isn't a failure" {
  ssh_config 'Host xps' 'Host web'
  mock_host web 0
  run_backup
  assert_status 0
  assert_backed_up web
  assert_output_contains "unable to login to xps, but it's intermittent"
}

@test "an intermittent host that's up gets backed up" {
  ssh_config 'Host xps'
  mock_host xps 0
  run_backup
  assert_status 0
  assert_backed_up xps
}

@test "intermittent hosts are matched by their whole name" {
  # Pieces of 'desk lenovo xps' (or regex matches for them), but not in it
  ssh_config 'Host xp' 'Host eno' 'Host x.s' 'Host desktop'
  run_backup
  assert_status 4
  assert_output_contains 'Services: xp eno x.s desktop'
}

@test "other ssh errors are failures, even for intermittent hosts" {
  ssh_config 'Host xps'
  mock_host xps 1
  run_backup
  assert_status 1
  assert_output_contains 'ERROR: unable to login to xps'
  assert_nothing_backed_up
}

#
# Failures
#

@test "an unreachable server is a failure, and the rest still get backed up" {
  ssh_config 'Host web' 'Host db'
  mock_host db 0
  run_backup
  assert_status 1
  assert_backed_up db
  assert_output_contains 'ERROR: unable to login to web'
  assert_output_contains 'Services: web'
}

@test "logging in as someone other than root is a failure" {
  ssh_config 'Host web'
  mock_host web 0 jim
  run_backup
  assert_status 1
  assert_output_contains 'logged into web as jim instead of root'
  assert_nothing_backed_up
}

@test "a failed rsync is a failure" {
  ssh_config 'Host web' 'Host db'
  mock_host web 0 root 23
  mock_host db 0
  run_backup
  assert_status 1
  assert_backed_up web db
  assert_output_contains 'Backup for web exit code: 23'
  assert_output_contains 'Services: web'
}

@test "failing to create the destination is a failure" {
  ssh_config 'Host web'
  mock_host web 0
  touch "${RSYNC_BACKUP_DIR}/web"  # a file where the directory should go
  run_backup
  assert_status 1
  assert_output_contains 'Creating the missing'
  assert_nothing_backed_up
}

@test "the exit status is the number of failures" {
  ssh_config 'Host a' 'Host b' 'Host c' 'Host d'
  mock_host d 0
  run_backup
  assert_status 3
  assert_output_contains 'Backup Failures: 3'
  assert_output_contains 'Services: a b c'
}

@test "256 failures still exit non-zero" {
  local hosts=() i
  for i in $(seq 256); do
    hosts+=("Host h${i}")
  done
  ssh_config "${hosts[@]}"
  run_backup
  assert_status 255
  assert_output_contains 'Backup Failures: 256'
}
