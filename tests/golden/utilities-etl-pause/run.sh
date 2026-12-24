# shellcheck shell=bash
# utilities/etl-pause.sh against stand-ins for crontab, hostname, id, ps, date, mail and sleep: pausing, unpausing
# and status, on QA and production, and each way a change can fail. input/crontab.prod is a copy of
# utilities/crontab.app_cspace.PROD. Unpausing must give back the crontab byte for byte.

export HOME="${PWD}/home" SOLR_LOG_DIR="${PWD}/logs"
export STATE="${PWD}/state"
mkdir -p bin home logs state
TOOL="${HOME}/etl-pause.sh"
cp "$REPO/utilities/etl-pause.sh" "${TOOL}"
chmod +x "${TOOL}"

# crontab stand-in. state/crontab-fails: "read", "install" (rejects a new file), "garble" (installs only half of
# one, once), "garble-always", or "race" (someone else edits it after the first read)
cat > bin/crontab <<'STUB'
#!/usr/bin/env bash
fails="$(cat "${STATE}/crontab-fails" 2>/dev/null)"
if [[ "$1" == "-l" ]]; then
  [[ "${fails}" != read && -f "${STATE}/crontab" ]] || { echo "no crontab for app_cspace" >&2; exit 1; }
  cat "${STATE}/crontab"
  if [[ "${fails}" == race ]]; then echo "# someone else's edit" >> "${STATE}/crontab"; rm "${STATE}/crontab-fails"; fi
  exit 0
fi
case "${fails}" in
  install) echo "bad minute" >&2; exit 1 ;;
  garble*) head -5 "$1" > "${STATE}/crontab"; [[ "${fails}" == garble ]] && rm "${STATE}/crontab-fails"; exit 0 ;;
esac
cp "$1" "${STATE}/crontab"
STUB
cat > bin/date <<'STUB'
#!/usr/bin/env bash
read -r day time < "${STATE}/now"
case "$1" in
  +%F) echo "${day}" ;;
  +%H:%M) echo "${time}" ;;
  +%Y%m%d%H%M%S) echo "${day//-/}${time/:/}00" ;;
  '+%Y-%m-%d %H:%M') echo "${day} ${time}" ;;
  '+%Y-%m-%d %H:%M %Z') echo "${day} ${time} PST" ;;
  '+%a %Y-%m-%d %H:%M %Z') echo "Day ${day} ${time} PST" ;;
  *) echo "unexpected date format: $1"; exit 1 ;;
esac
STUB
# shellcheck disable=SC2016  # expanded by the stand-ins, not here
{
  printf '#!/bin/sh\ncat "$STATE/host"\n' > bin/hostname
  printf '#!/bin/sh\ncat "$STATE/user"\n' > bin/id
  printf '#!/bin/sh\ncat "$STATE/ps"\n' > bin/ps
  printf '#!/bin/sh\necho "MAIL $*"; cat\n' > bin/mail
  printf '#!/bin/sh\necho "(slept $1; the run ended)"; : > "$STATE/ps"\n' > bin/sleep
}
chmod +x bin/*
export PATH="${PWD}/bin:${PATH}"

# a server with the production crontab, nothing running and no history
fresh() {
  rm -rf "${HOME}/.etl-pause" "${STATE:?}"/*
  cp crontab.prod "${STATE}/crontab"
  echo "$1" > "${STATE}/host"
  echo app_cspace > "${STATE}/user"
  echo "2026-12-23 16:00" > "${STATE}/now"
  : > "${STATE}/ps"
  echo; echo "######## $2"
}
t() {
  echo "\$ etl-pause.sh $*"
  bash "${TOOL}" "$@" 2>&1 < "${ANSWER:-/dev/null}" | sed "s|${PWD}|<dir>|g"
  echo "[exit ${PIPESTATUS[0]}]"
}
unchanged() { if cmp -s crontab.prod "${STATE}/crontab"; then echo "crontab: as it was"; else echo "crontab: CHANGED"; fi; }
fails() { echo "$1" > "${STATE}/crontab-fails"; }
why=(--by "A. Person" --reason "50% test & 'quotes' \\1 one_job.sh")

printf 'starting solr refresh Tue Dec 22 21:01:01 PST 2026\nOK: x\ndone with solr refresh Tue Dec 22 23:04:09 PST 2026\n' > logs/refresh.log
echo blacklight-prod > right; echo yes > wrong

fresh blacklight-qa "QA: status, dry run, pause twice, unpause twice"
t status
t pause "${why[@]}" --dry-run; unchanged; ls -A "${HOME}"
t pause "${why[@]}" --until 2027-01-05
t status
t pause --by "B. Person" --reason "again"
t unpause --by "B. Person" --dry-run
t unpause --by "B. Person"; unchanged
t unpause --by "B. Person"; unchanged
sed "s/^/  /" "${HOME}/.etl-pause/history.log"
for f in "${HOME}"/.etl-pause/crontab.*; do echo "${f##*/}"; done

fresh blacklight-prod "production asks for the server's name"
t pause "${why[@]}"; unchanged
ANSWER=wrong t pause "${why[@]}"; unchanged
ANSWER=right t pause "${why[@]}"
t unpause --by "A. Person"
ANSWER=right t unpause --by "A. Person"; unchanged

fresh somewhere-else "an unknown server is treated as production"
ANSWER=wrong t pause "${why[@]}"; unchanged

fresh blacklight-qa "a run in progress is reported and left alone; an editor or a log viewer isn't a run"
cat > state/ps <<'PS'
  101       10:02 vi one_job.sh
  102       10:02 tail -f /cspace/solr_logs/pahma.solr_extract_public.log
  103       10:02 grep one_job.sh refresh.log
PS
t status
cat > state/ps <<'PS'
  200    01:10:02 /bin/sh -c ${HOME}/one_job.sh
  201    01:10:02 bash /home/app_cspace/one_job.sh
  202       10:02 bash ./oj.pahma.sh
  203       10:02 /bin/bash -x /home/app_cspace/solrdatasources/pahma/solrETL-public.sh pahma
  204       00:02 python3 /home/app_cspace/solrdatasources/common/serena_refresh.py pahma x
PS
t pause "${why[@]}" --wait

fresh blacklight-qa "a reminder: not before --until, from then on until unpaused"
t pause "${why[@]}" --until 2027-01-05 --remind person@example.edu
echo "2027-01-04 08:30" > state/now; t remind
echo "2027-01-05 08:30" > state/now; t remind
t unpause --by "A. Person"; unchanged
t remind

fresh blacklight-prod "auto-unpause: not early, then at its time without asking, leaving the crontab as it was"
auto=(--auto-unpause "2026-12-24 08:09")
ANSWER=right t pause "${why[@]}" "${auto[@]}"
t status
echo "2026-12-24 08:08" > state/now; t auto-unpause
echo "2026-12-24 08:09" > state/now; t auto-unpause; unchanged
t auto-unpause; unchanged
sed "s|${PWD}|<dir>|g; s/^/  /" "${HOME}/.etl-pause/auto-unpause.log"
sed "s/^/  /" "${HOME}/.etl-pause/history.log"

fresh blacklight-qa "auto-unpause: unpausing sooner cancels it; status warns if it was missed or its line is gone"
t pause "${why[@]}" "${auto[@]}" > /dev/null
t unpause --by "A. Person" > /dev/null; unchanged
t pause "${why[@]}" "${auto[@]}" > /dev/null
echo "2026-12-24 08:10" > state/now; t status | grep -A 2 -E 'unpauses|WARNING'
sed -i.bak '/sh auto-unpause$/d' state/crontab; t status | grep WARNING
rm state/crontab.bak; t unpause --by "A. Person" > /dev/null; unchanged

fresh blacklight-qa "a pause made by hand"
sed -E '/^[^#].*one_job\.sh/ s/^/#ETL-PAUSED# /' crontab.prod > state/crontab
t status
t unpause --by "A. Person"; unchanged

fresh blacklight-qa "the crontab file is installed again during a pause"
t pause "${why[@]}" > /dev/null
cp crontab.prod state/crontab
t status
t unpause --by "A. Person"; unchanged
t status | grep -c WARNING

fresh blacklight-qa "the ETL line is added a second time during a pause"
t pause "${why[@]}" > /dev/null
grep '^01 21' crontab.prod >> state/crontab
t status
t unpause --by "A. Person"

fresh blacklight-qa "other people's edits during a pause are kept"
t pause "${why[@]}" > /dev/null
echo "5 5 * * * new-job" >> state/crontab
t unpause --by "A. Person" > /dev/null
diff crontab.prod state/crontab

fresh blacklight-qa "failures: nothing changes, or the old crontab comes back"
fails read; t status; t pause "${why[@]}"; rm state/crontab-fails
fails install; t pause "${why[@]}"; unchanged; rm state/crontab-fails
fails garble; t pause "${why[@]}"; unchanged
fails race; t pause "${why[@]}"; diff crontab.prod state/crontab
fresh blacklight-qa "failure: the old crontab can't be put back"
fails garble-always; t pause "${why[@]}"
fresh blacklight-qa "failure: no room for the backup"
: > "${HOME}/.etl-pause"; t pause "${why[@]}" 2>&1 | grep -v '^mkdir'; unchanged; rm "${HOME}/.etl-pause"

fresh blacklight-qa "no ETL line, and an empty crontab"
sed '/^01 21/ s/^/# /' crontab.prod > state/crontab; t status; t pause "${why[@]}"
: > state/crontab; t pause "${why[@]}"

fresh blacklight-qa "wrong user and wrong options"
echo ssm-user > state/user; t status; echo app_cspace > state/user
for args in "" "stop" "pause" "pause --by A" "pause --by --reason" "pause --by A --reason B --until tomorrow" \
  "pause --by A --reason B --until 2026-12-23" "pause --by A --reason B --remind x;y" "unpause" \
  "unpause --by A --reason B" "status --dry-run"; do
  # shellcheck disable=SC2086  # split into separate options on purpose
  t ${args} | grep -E '^(\$|etl-pause|\[exit)'
done
for when in "2026-12-23 16:00" "2026-12-24" "2026-12-24 2:00" "2026-12-24 24:00" "2027-02-29 02:00" "2027-04-31 02:00"; do
  t pause --by A --reason B --auto-unpause "${when}" | grep -E '^(\$|etl-pause|\[exit)'
done
t unpause --by A --auto-unpause "2026-12-24 02:00" | grep -E '^(etl-pause|\[exit)'
t pause --by A --reason "two
lines" | grep -E '^(etl-pause|\[exit)'
unchanged
