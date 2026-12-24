#!/usr/bin/env bash
#
# Pause and unpause the nightly Solr ETL on blacklight-qa or blacklight-prod. How-to: docs/pausing-the-etl.md
#
# A pause comments out the ETL's line in app_cspace's crontab, and says who, when and why beside it. So it needs
# no deploy, a redeploy neither undoes it nor is affected by it, and `crontab -l` shows it. A run in progress is
# never touched, and runs started by hand (oj.<museum>.sh, one_job.sh) still work.

set -uo pipefail

PAUSED='#ETL-PAUSED# '        # put in front of each crontab line that starts the ETL
NOTE='#ETL-PAUSE-NOTE# '      # who, when, why
# shellcheck disable=SC2016  # cron expands ${HOME}, not this script
REMINDER='30 8 * * * ${HOME}/etl-pause.sh remind'  # added to the crontab by --remind
# --auto-unpause adds "MM HH DD MM * ${HOME}/etl-pause.sh auto-unpause"; this matches that line, in grep and awk
AUTO_LINE='^[0-9]+ [0-9]+ [0-9]+ [0-9]+ [*] [$][{]HOME[}]/etl-pause[.]sh auto-unpause$'
DIR="${HOME}/.etl-pause"      # crontab backups and history.log; redeploy-etl.sh doesn't touch it
ETL_LINE='(one_job|oj\.[a-z]+)\.sh'

usage() {
  cat <<'USAGE'
Usage:
  etl-pause.sh status
  etl-pause.sh pause --by "NAME" --reason "WHY" [--until YYYY-MM-DD] [--remind EMAIL]
                     [--auto-unpause "YYYY-MM-DD HH:MM"] [--wait] [--dry-run]
  etl-pause.sh unpause --by "NAME" [--dry-run]

Run it as app_cspace (sudo -iu app_cspace). Production asks you to type the server's name first.

  pause     stops future nightly runs. A run in progress carries on to its end.
  unpause   the next nightly run starts at its usual time. Nothing starts now.
  status    says whether the ETL is paused, by whom, since when and why. Changes nothing.

  --until   when you expect to unpause. This doesn't unpause it: status says when it's overdue.
  --auto-unpause  unpause by itself at this server time (Pacific). Unpausing sooner cancels it. In production,
            confirming the pause also approves this.
  --remind  mail this address at 08:30 each morning while paused; with --until, from that date on.
  --wait    after pausing, wait for a run in progress to finish. Ctrl-C stops the waiting, not the pause.
  --dry-run show the crontab change without making it.
USAGE
}

die() { echo "etl-pause.sh: $*" >&2; exit 1; }
bad_usage() { echo "etl-pause.sh: $*" >&2; usage >&2; exit 2; }

################################################################################
# what is true now
################################################################################
# Sets ENVIRONMENT and HOST. Anything that isn't clearly QA counts as production.
find_environment() {
  HOST="$(hostname)"
  HOST="${HOST%%.*}"
  case "${HOST}" in
    *prod*) ENVIRONMENT=PRODUCTION ;;
    *qa*) ENVIRONMENT=QA ;;
    *) ENVIRONMENT="UNKNOWN (treated as production)" ;;
  esac
}

# Reads the crontab into the file $1. Fails rather than treat an unreadable crontab as an empty one.
read_crontab() {
  crontab -l > "$1" 2> "${TMP}/crontab.err" || die "can't read the crontab: $(cat "${TMP}/crontab.err")"
  [[ -s "$1" ]] || die "the crontab is empty"
}

active_lines() { grep -E "^[[:space:]]*[^#[:space:]].*${ETL_LINE}" "$1"; }
paused_lines() { grep "^${PAUSED}" "$1"; }
note() { sed -n "s/^${NOTE}$2: //p" "$1" | head -1; }

# The ETL's processes, whoever started them: "<pid> <elapsed> <command>"
running() {
  # shellcheck disable=SC2009  # pgrep can't show the elapsed time
  ps -Aww -o pid= -o etime= -o args= |
    grep -E '^ *[0-9]+ +[^ ]+ +([^ ]*/)?((ba)?sh|python3)( -[a-z]+)* +([^ ]*/)?(one_job|oj\.[a-z]+|solrETL-[a-z]+|bampfa_collectionitems_vw|post_to_solr|serena-refresh|serena_refresh)\.(sh|py)( |$)'
}

show_running() {
  if running > "${TMP}/running"; then
    echo "Running now:  YES, an ETL run is in progress. Don't kill it: a museum's search could be left empty."
    sed 's/^ */                /' "${TMP}/running" | cut -c1-150
  else
    echo "Running now:  no"
  fi
}

show_status() {
  local tab="$1" until_date by auto
  echo "Server:       ${HOST}, ${ENVIRONMENT}"
  echo "Server time:  $(date '+%a %Y-%m-%d %H:%M %Z')"
  if paused_lines "${tab}" > /dev/null; then
    if active_lines "${tab}" > /dev/null; then
      echo "Nightly ETL:  PARTLY PAUSED. These crontab lines will still run:"
      active_lines "${tab}" | sed 's/^/                /'
    else
      echo "Nightly ETL:  PAUSED"
    fi
    by="$(note "${tab}" by)"
    if [[ -n "${by}" ]]; then
      echo "  by:         ${by}"
      echo "  since:      $(note "${tab}" since)"
      echo "  reason:     $(note "${tab}" reason)"
      until_date="$(note "${tab}" until)"
      echo "  until:      ${until_date:-no date given}"
      if [[ -n "${until_date}" && ! "$(date +%F)" < "${until_date}" ]]; then
        echo "  OVERDUE:    it was expected to end by ${until_date}. Unpause it if the reason is gone."
      fi
      auto="$(note "${tab}" auto-unpause)"
      echo "  unpauses:   ${auto:-only by hand}"
      if [[ -n "${auto}" ]] && ! grep -qE "${AUTO_LINE}" "${tab}"; then
        echo "  WARNING:    the crontab line that would unpause it is missing. Unpause it by hand."
      elif [[ -n "${auto}" && "$(date '+%Y-%m-%d %H:%M')" > "${auto}" ]]; then
        echo "  WARNING:    it should have unpaused at ${auto} and didn't. See ${DIR}/auto-unpause.log,"
        echo "              then unpause it by hand."
      fi
      echo "  reminder:   $(note "${tab}" remind | grep . || echo none)"
    else
      echo "  by hand, without this tool, so there's no record of who or why"
    fi
    echo "Paused lines:"
    paused_lines "${tab}" | sed "s/^${PAUSED}/                /"
  elif active_lines "${tab}" > /dev/null; then
    echo "Nightly ETL:  SCHEDULED, by these crontab lines:"
    active_lines "${tab}" | sed 's/^/                /'
    if last_was_pause; then
      echo "  WARNING:    the last thing this tool did was pause it, so someone has unpaused it another way"
      echo "              (perhaps by installing a crontab file). The pause: $(tail -1 "${DIR}/history.log" | tr '\t' ' ')"
    fi
  else
    echo "Nightly ETL:  NOT SCHEDULED. The crontab has no active ETL line, and none paused by this tool."
    grep -E "^[[:space:]]*#.*[0-9*].*${ETL_LINE}" "${tab}" | sed 's/^/  commented out: /'
  fi
  show_running
  if [[ -n "${SOLR_LOG_DIR:-}" && -r "${SOLR_LOG_DIR}/refresh.log" ]]; then
    echo "Last runs:"
    grep -aE '^(starting|done with) solr refresh' "${SOLR_LOG_DIR}/refresh.log" | tail -2 | sed 's/^/                /'
  fi
}

################################################################################
# changing the crontab
################################################################################
confirm() {
  local answer
  [[ "${ENVIRONMENT}" == QA ]] && return
  [[ "${COMMAND}" == auto-unpause ]] && return  # approved when the pause was confirmed
  echo
  echo "This changes the nightly ETL on ${HOST}, ${ENVIRONMENT}."
  printf 'Type the server name (%s) to go ahead: ' "${HOST}"
  read -r answer || answer=""
  echo
  [[ "${answer}" == "${HOST}" ]] || die "not confirmed; nothing changed"
}

# Shows, confirms, backs up, installs and checks: change_crontab <old file> <new file> <pause|unpause> <history text>
change_crontab() {
  local old="$1" new="$2" what="$3" text="$4" backup
  echo
  echo "Crontab change:"
  diff "${old}" "${new}" | grep '^[<>]' | sed 's/^</  -/; s/^>/  +/'
  if [[ ${DRY_RUN} -eq 1 ]]; then
    echo
    echo "Dry run: nothing changed."
    exit 0
  fi
  confirm

  read_crontab "${TMP}/again"
  cmp -s "${old}" "${TMP}/again" || die "someone else changed the crontab just now; nothing changed. Run it again."

  mkdir -p "${DIR}" || die "can't create ${DIR}; nothing changed"
  backup="${DIR}/crontab.$(date +%Y%m%d%H%M%S).before-${what}"
  cp "${old}" "${backup}"
  cmp -s "${old}" "${backup}" || die "can't write the backup ${backup}; nothing changed"

  if ! crontab "${new}" || ! crontab -l > "${TMP}/after" || ! cmp -s "${new}" "${TMP}/after"; then
    echo "etl-pause.sh: the new crontab didn't install correctly; putting the old one back" >&2
    crontab "${backup}"
    crontab -l > "${TMP}/after"
    cmp -s "${backup}" "${TMP}/after" ||
      die "COULDN'T RESTORE the crontab. Restore it by hand: crontab ${backup}"
    die "the old crontab is back; nothing changed"
  fi
  add_history "${what}" "${text}"
  echo "Backup: ${backup}"
}

add_history() {
  printf '%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M %Z')" "$1" "$2" >> "${DIR}/history.log" ||
    echo "WARNING: couldn't write ${DIR}/history.log" >&2
}

# True when this tool's last recorded change was a pause
last_was_pause() { [[ -f "${DIR}/history.log" && "$(tail -1 "${DIR}/history.log" | cut -f2)" == pause ]]; }

do_pause() {
  local old="${TMP}/old" new="${TMP}/new"
  read_crontab "${old}"
  if ! active_lines "${old}" > /dev/null; then
    paused_lines "${old}" > /dev/null || die "the crontab has no ETL line to pause; see: etl-pause.sh status"
    echo "Already paused; nothing changed. To change its details, unpause and pause again."
    echo
    show_status "${old}"
  else
    # the notes go above the first ETL line; an earlier pause's notes and reminder are replaced
    {
      echo "by: ${BY}"
      echo "since: $(date '+%Y-%m-%d %H:%M %Z')"
      echo "reason: ${REASON}"
      [[ -n "${UNTIL}" ]] && echo "until: ${UNTIL}"
      [[ -n "${AUTO}" ]] && echo "auto-unpause: ${AUTO}"
      [[ -n "${REMIND}" ]] && echo "remind: ${REMIND}"
    } | sed "s/^/${NOTE}/" > "${TMP}/notes"
    if [[ -n "${REMIND}" ]]; then
      echo "${REMINDER}" >> "${TMP}/notes"
    fi
    if [[ -n "${AUTO}" ]]; then
      # "2026-12-24 02:00" becomes "0 2 24 12 *"; 10# because 08 and 09 aren't octal
      echo "$((10#${AUTO:14:2})) $((10#${AUTO:11:2})) $((10#${AUTO:8:2})) $((10#${AUTO:5:2})) * \${HOME}/etl-pause.sh auto-unpause" \
        >> "${TMP}/notes"
    fi
    awk -v etl="${ETL_LINE//\\/\\\\}" -v paused="${PAUSED}" -v note="${NOTE}" -v reminder="${REMINDER}" -v auto="${AUTO_LINE}" \
      -v notes="${TMP}/notes" '
      index($0, note) == 1 || $0 == reminder || $0 ~ auto { next }
      $0 ~ etl && ($0 !~ /^[ \t]*#/ || index($0, paused) == 1) {
        if (!done) { while ((getline line < notes) > 0) print line; done = 1 }
        if (index($0, paused) != 1) $0 = paused $0
      }
      { print }' "${old}" > "${new}" || die "couldn't prepare the new crontab; nothing changed"
    active_lines "${new}" > /dev/null && die "couldn't prepare the new crontab; nothing changed"
    echo "Pausing the nightly ETL on ${HOST}, ${ENVIRONMENT}."
    show_running
    change_crontab "${old}" "${new}" pause "by ${BY}; reason: ${REASON}; until: ${UNTIL:-no date}${AUTO:+; auto-unpause: ${AUTO}}"
    echo
    if [[ -n "${AUTO}" ]]; then
      echo "PAUSED: no nightly run will start on ${HOST} until it unpauses by itself at ${AUTO} (server time)."
    else
      echo "PAUSED: no nightly run will start on ${HOST} until you unpause it."
    fi
    if running > /dev/null; then
      echo "The run in progress carries on to its end; only later runs are paused."
    fi
    echo "Runs started by hand (such as ./oj.pahma.sh) still work."
    echo "To undo: ~/etl-pause.sh unpause --by \"${BY}\""
  fi
  if [[ ${WAIT} -eq 1 && ${DRY_RUN} -eq 0 ]]; then
    while running > /dev/null; do
      echo "$(date +%H:%M) waiting for the run in progress to finish (Ctrl-C stops waiting; the pause stays)"
      sleep 60
    done
    echo "No ETL run is in progress."
  fi
}

do_unpause() {
  local old="${TMP}/old" new="${TMP}/new" twice
  read_crontab "${old}"
  if ! paused_lines "${old}" > /dev/null; then
    echo "Not paused by this tool; nothing changed."
    echo
    show_status "${old}"
    # clears status's warning about a pause that was undone another way
    if [[ ${DRY_RUN} -eq 0 ]] && last_was_pause; then
      add_history unpause "by ${BY}; it had already been unpaused another way"
    fi
    return
  fi
  grep -v "^${NOTE}" "${old}" | grep -vxF "${REMINDER}" | grep -vE "${AUTO_LINE}" | sed "s/^${PAUSED}//" > "${new}"
  # a crontab file installed during the pause could have added the line again: never schedule the ETL twice
  twice="$(active_lines "${new}" | sed 's/[[:space:]]\{1,\}/ /g' | sort | uniq -d)"
  [[ -z "${twice}" ]] || die "unpausing would schedule this twice; remove one copy first (crontab -e): ${twice}"
  echo "Unpausing the nightly ETL on ${HOST}, ${ENVIRONMENT}."
  show_running
  change_crontab "${old}" "${new}" unpause "by ${BY}"
  echo
  echo "UNPAUSED: nothing starts now. The ETL runs next at its usual time (server time is $(date +%H:%M)):"
  active_lines "${new}" | sed 's/^/  /'
}

# Run by cron at the --auto-unpause time. Cron lines have no year, so it checks the full date in the notes.
do_auto_unpause() {
  local tab="${TMP}/auto" auto
  mkdir -p "${DIR}" && exec >> "${DIR}/auto-unpause.log" 2>&1
  echo "== $(date '+%Y-%m-%d %H:%M %Z')"
  read_crontab "${tab}"
  auto="$(note "${tab}" auto-unpause)"
  if [[ -z "${auto}" || "$(date '+%Y-%m-%d %H:%M')" < "${auto}" ]]; then
    echo "Not due (${auto:-no time recorded}); nothing changed."
    return
  fi
  BY="cron, as scheduled by $(note "${tab}" by)"
  do_unpause
}

# Run by cron each morning during a pause that has --remind
do_remind() {
  local tab="${TMP}/old" to until_date
  read_crontab "${tab}"
  paused_lines "${tab}" > /dev/null || return 0
  to="$(note "${tab}" remind)"
  until_date="$(note "${tab}" until)"
  [[ -n "${to}" ]] || return 0
  [[ -n "${until_date}" && "$(date +%F)" < "${until_date}" ]] && return 0
  {
    echo "The nightly Solr ETL on ${HOST} is still paused, so its search data isn't being updated."
    echo "To unpause it, as app_cspace on ${HOST}: ~/etl-pause.sh unpause --by \"YOUR NAME\""
    echo
    show_status "${tab}"
  } | mail -r "cspace-support@lists.berkeley.edu" -s "[${HOST}] The nightly Solr ETL is still paused" -- "${to}"
}

################################################################################
# start here
################################################################################
COMMAND="${1:-}"
[[ $# -gt 0 ]] && shift
case "${COMMAND}" in
  pause|unpause|status|remind|auto-unpause) ;;
  -h|--help|help) usage; exit 0 ;;
  '') bad_usage "say pause, unpause or status" ;;
  *) bad_usage "unknown command: ${COMMAND}" ;;
esac

BY="" REASON="" UNTIL="" REMIND="" AUTO="" WAIT=0 DRY_RUN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --by|--reason|--until|--remind|--auto-unpause)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || bad_usage "$1 needs a value"
      [[ "$2" != *[[:cntrl:]]* ]] || bad_usage "$1 must be one line of plain text"
      case "$1" in
        --by) BY="$2" ;;
        --reason) REASON="$2" ;;
        --until) UNTIL="$2" ;;
        --remind) REMIND="$2" ;;
        --auto-unpause) AUTO="$2" ;;
      esac
      shift 2 ;;
    --wait) WAIT=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) bad_usage "unknown option: $1" ;;
  esac
done

case "${COMMAND}" in
  pause)
    [[ -n "${BY}" && -n "${REASON}" ]] || bad_usage "pause needs --by and --reason"
    if [[ -n "${UNTIL}" ]]; then
      [[ "${UNTIL}" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] ||
        bad_usage "--until must be a date like 2027-01-05"
      [[ "$(date +%F)" < "${UNTIL}" ]] || bad_usage "--until must be after today"
    fi
    if [[ -n "${AUTO}" ]]; then
      [[ "${AUTO}" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])\ ([01][0-9]|2[0-3]):[0-5][0-9]$ ]] ||
        bad_usage "--auto-unpause must be a date and 24-hour time like \"2027-01-05 02:00\""
      # cron would never run a date that doesn't exist
      case "${AUTO:5:5}" in
        02-3?|04-31|06-31|09-31|11-31) bad_usage "--auto-unpause: there is no ${AUTO:0:10}" ;;
        02-29) (( ${AUTO:0:4} % 4 == 0 )) || bad_usage "--auto-unpause: there is no ${AUTO:0:10}" ;;
      esac
      [[ "$(date '+%Y-%m-%d %H:%M')" < "${AUTO}" ]] || bad_usage "--auto-unpause must be later than now"
    fi
    [[ -z "${REMIND}" || "${REMIND}" =~ ^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+$ ]] || bad_usage "--remind needs one email address"
    if [[ -n "${REMIND}${AUTO}" ]]; then
      { [[ -x "${HOME}/etl-pause.sh" ]] && grep -q 'do_auto_unpause' "${HOME}/etl-pause.sh"; } ||
        die "--remind and --auto-unpause need this version of the tool installed as ${HOME}/etl-pause.sh"
    fi
    ;;
  unpause)
    [[ -n "${BY}" ]] || bad_usage "unpause needs --by"
    [[ -z "${REASON}${UNTIL}${REMIND}${AUTO}" && ${WAIT} -eq 0 ]] || bad_usage "unpause takes only --by and --dry-run"
    ;;
  *)
    [[ -z "${BY}${REASON}${UNTIL}${REMIND}${AUTO}" && ${WAIT} -eq 0 && ${DRY_RUN} -eq 0 ]] ||
      bad_usage "${COMMAND} takes no options"
    ;;
esac

[[ "$(id -un)" == app_cspace ]] || die "run this as app_cspace (sudo -iu app_cspace), not $(id -un)"

umask 077
TMP="$(mktemp -d)" || die "can't create a temporary folder"
trap 'rm -rf "${TMP}"' EXIT
trap 'exit 130' INT TERM

find_environment
SOLR_LOG_DIR="${SOLR_LOG_DIR:-/cspace/solr_logs}"

# in braces, so bash has read it all before it runs, even if a redeploy replaces this file meanwhile
{
  case "${COMMAND}" in
    status) read_crontab "${TMP}/old"; show_status "${TMP}/old" ;;
    pause) do_pause ;;
    unpause) do_unpause ;;
    remind) do_remind ;;
    auto-unpause) do_auto_unpause ;;
  esac
  exit
}
