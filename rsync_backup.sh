#!/bin/bash
# A shell script to backup linux systems via rsync onto our Synology
#
# Nothing wild; it started with excludes from the Arch Wiki and I added a few
# that met my needs. This script dynamically reads the SSH config and runs rsync
# across all hosts it finds. Also, you can pass it the name of a specific server
# for a single rsync backup run if troubleshooting your excludes.
#
# v1.11
# Jim Bair

# For laptops, desktops; anything that's not up all the time
intermittent="${RSYNC_BACKUP_INTERMITTENT-desk lenovo xps}"

# Hosts in the SSH config we never back up, like server names that break bash
skip="${RSYNC_BACKUP_SKIP-let}"

# Catch failures from servers that should be up all the time
failures=0
failed_services=''

# Backups go here
backupdir="${RSYNC_BACKUP_DIR:-/volume1/jim/Backups/servers}"

# Our excludes live next to this script, so it can be run from anywhere.
# If they aren't there, look in the current directory like we used to.
excludes="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rsync_excludes.txt"
[[ -s "${excludes}" ]] || excludes="${PWD}/rsync_excludes.txt"

usage() {
  echo "Usage: $(basename "$0") [SERVER]"
}

# Do some basic validation
if [[ $# -gt 1 ]]; then
  echo "ERROR: Too many arguments provided."
  usage
  exit 1
elif [[ "$1" == '-h' || "$1" == '--help' ]]; then
  usage
  exit 0
elif [[ "$1" == -* ]]; then
  echo "ERROR: Unknown option: $1"
  usage
  exit 1
elif [[ ! -d "${backupdir}" ]]; then
  echo "ERROR: Backup destination is missing"
  exit 1
elif [[ ! -s ~/.ssh/config ]]; then
  echo "ERROR: SSH config is missing."
  exit 1
elif [[ ! -s "${excludes}" ]]; then
  echo "ERROR: rsync_excludes.txt is missing."
  exit 1
fi

# Is the name ($1) in the space separated list ($2)?
# Only whole names count: 'xp' is not in 'desk lenovo xps'
in_list() {
  local name
  for name in $2; do
    [[ "${name}" == "$1" ]] && return 0
  done
  return 1
}

# Lists the hosts in our SSH config: the first name on each Host line.
# ssh_config keywords aren't case sensitive, so Host, host and HOST all count.
# Patterns like 'Host *' or 'Host !foo' aren't hosts, so those are skipped.
list_hosts() {
  awk 'tolower($1) == "host" && $2 !~ /[*?!]/ && !seen[$2]++ { print $2 }' ~/.ssh/config
}

# Does the actual backup work
# Expects the server we can login to
# using ssh as root as the only argument
fetchLatest() {

  local host="$1" user ec dest

  # For server names that break bash, or that we never back up
  if in_list "${host}" "${skip}"; then
    echo "[$(date)] INFO: Skipping ${host}; it's in the skip list"
    return 0
  fi

  echo "[$(date)] INFO: Attempting backup of ${host}"

  ####################
  # Sanity check ssh #
  ####################
  user=$(ssh "${host}" whoami 2>/dev/null)
  ec=$?

  # If SSH fails but it's in our intermittent group, then move along
  if [[ ${ec} -eq 255 ]]; then
    if in_list "${host}" "${intermittent}"; then
      echo "[$(date)] INFO: unable to login to ${host}, but it's intermittent; skipping it"
      return 0
    fi
    # If we are still here then we are not in the excludes
    echo "[$(date)] ERROR: unable to login to ${host}"
    failures=$((failures+1))
    failed_services="${failed_services} ${host}"
    return 1
  # If SSH fails for any other reason
  elif [[ ${ec} -ne 0 ]]; then
    echo "[$(date)] ERROR: unable to login to ${host}"
    failures=$((failures+1))
    failed_services="${failed_services} ${host}"
    return 1
  # If we login but we aren't root
  elif [[ "${user}" != 'root' ]]; then
    echo "[$(date)] ERROR: logged into ${host} as ${user} instead of root."
    failures=$((failures+1))
    failed_services="${failed_services} ${host}"
    return 1
  fi

  dest="${backupdir}/${host}"
  echo -e "\n[$(date)] Backing up ${host} to ${dest}"
  if ! mkdir -p "${dest}"; then
    echo "[$(date)] ERROR: Creating the missing ${dest} failed. Skipping ${host}"
    failures=$((failures+1))
    failed_services="${failed_services} ${host}"
    return 1
  fi

  # All of this shellcode just to run rsync?
  echo "[$(date)] Running backup for ${host}"
  rsync -ave ssh --no-perms --no-owner --no-group --delete-excluded --exclude-from "${excludes}" "${host}:/" "${dest}"
  ec=$?

  echo -e "[$(date)] Backup for ${host} exit code: ${ec}"

  # Catch failures from servers that should be up all the time
  if [[ "${ec}" -ne 0 ]]; then
    failures=$((failures+1))
    failed_services="${failed_services} ${host}"
  fi

}

# If we have one server, run that
if [[ -n "$1" ]]; then
  fetchLatest "$1"
# Otherwise, back them all up
else
  for host in $(list_hosts); do
    fetchLatest "${host}"
  done
fi

# All done
echo "[$(date)] Backup Failures: ${failures}"
if [[ "${failures}" -gt 0 ]]; then
  echo "[$(date)] Services:${failed_services}"
fi

# Exit codes wrap around at 256, so 256 failures would look like success
[[ "${failures}" -gt 255 ]] && failures=255
exit "${failures}"
