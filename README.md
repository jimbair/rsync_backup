# rsync_backup

[![ShellCheck](https://github.com/jimbair/rsync_backup/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/jimbair/rsync_backup/actions/workflows/shellcheck.yml) [![Tests](https://github.com/jimbair/rsync_backup/actions/workflows/tests.yml/badge.svg)](https://github.com/jimbair/rsync_backup/actions/workflows/tests.yml) [![Dependabot Updates](https://github.com/jimbair/rsync_backup/actions/workflows/dependabot/dependabot-updates/badge.svg)](https://github.com/jimbair/rsync_backup/actions/workflows/dependabot/dependabot-updates)

A shell script to backup linux systems via rsync onto our Synology

Nothing wild; it started with excludes from the Arch Wiki and I added a few
that met my needs. This script dynamically reads the SSH config and runs rsync
across all hosts it finds. Also, you can pass it the name of a specific server
for a single rsync backup run if troubleshooting your excludes.

## Usage

    ./rsync_backup.sh          # back up every host in ~/.ssh/config
    ./rsync_backup.sh SERVER   # back up just that one

Each `Host` line in `~/.ssh/config` is a host to back up, by the first name on
the line; wildcard patterns like `Host *` are left out. The script logs in to
each host as root and mirrors its `/` into `<backup dir>/<host>`, leaving out
everything in `rsync_excludes.txt`, which lives next to the script. It exits
with the number of hosts that failed.

It's mostly run on our Synology, but works on any Linux host with bash 4.4 or
newer and rsync 3; set `RSYNC_BACKUP_DIR` to back up somewhere other than the
NAS. The hosts being backed up need rsync installed too.

The settings at the top of the script can also be set from the environment:

| Variable                    | Default                        | What it's for                                  |
| --------------------------- | ------------------------------ | ---------------------------------------------- |
| `RSYNC_BACKUP_DIR`          | `/volume1/jim/Backups/servers` | Where the backups go                           |
| `RSYNC_BACKUP_INTERMITTENT` | `desk lenovo xps`              | Hosts that aren't always up, so offline is OK  |
| `RSYNC_BACKUP_SKIP`         | `let`                          | Hosts in the SSH config to never back up       |

## Tests

[ShellCheck](https://www.shellcheck.net/) lints the scripts, and the tests use
[bats](https://github.com/bats-core/bats-core). On a Mac, run
`brew install shellcheck bats-core`, then from the repo:

    shellcheck rsync_backup.sh test/*.bats test/test_helper.bash test/mocks/*
    bats test/

The tests swap `ssh` and `rsync` for the stand-ins in `test/mocks`, so they
never touch a real host. The `real rsync:` tests run the real rsync against a
fake root filesystem to check `rsync_excludes.txt`. They need rsync 3 or newer,
so on a Mac they're skipped unless Homebrew's rsync comes before macOS's
openrsync in your `PATH`. The tests run the script with `/bin/bash`, which on a
Mac is 3.2; `TEST_BASH=/opt/homebrew/bin/bash bats test/` uses Homebrew's bash
instead.

GitHub Actions runs ShellCheck and the tests on every push to main and on
pull requests: on Ubuntu with its current bash, and on AlmaLinux 8 with bash
4.4, the same version as our Synology.
