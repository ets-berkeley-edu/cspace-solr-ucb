# Pausing the nightly Solr ETL

`utilities/etl-pause.sh` pauses and unpauses the nightly ETL on blacklight-qa or blacklight-prod. Run it as
`app_cspace`, on the server, as `~/etl-pause.sh`.

```bash
~/etl-pause.sh status
~/etl-pause.sh pause --by "Your Name" --reason "why" --until 2027-01-05 --dry-run
~/etl-pause.sh pause --by "Your Name" --reason "why" --until 2027-01-05
~/etl-pause.sh unpause --by "Your Name"
```

Each server is paused on its own. In production, the tool asks you to type the server's name before it changes
anything. `--until` is optional.

## What it does

The only thing that starts the ETL is one line in `app_cspace`'s crontab (21:01 Pacific). Pausing comments it out and
writes who, when and why above it; unpausing puts it back exactly as it was. Other people's changes to the crontab in
the meantime are kept.

- **A run in progress is never touched.** The pause applies from the next night. Never kill a run: a museum's core is
  emptied before it's loaded, so its search could be left empty. `--wait` waits for the run to finish.
- **Runs started by hand still work** while paused: `./oj.pahma.sh`, and `./one_job.sh` too. The pause is only of the
  schedule.
- **Unpausing starts nothing.** The next run is at the usual time. If a run started by hand is still going, wait for it
  to finish before 21:01, or unpause after 21:01: two runs of one museum at once can overwrite each other's files.
- **A redeploy doesn't unpause it.** `redeploy-etl.sh` doesn't touch the crontab, whichever version it deploys.
- **Installing a crontab file does.** `crontab <file>`, for example with `utilities/crontab.app_cspace.PROD`, replaces
  the paused line. `status` then warns that the pause was undone another way.
- **It unpauses by itself only if you ask:** `--auto-unpause "2026-12-24 02:00"`, in the server's (Pacific) time. It
  adds a line to the crontab for that time, and unpausing removes it, so unpausing sooner cancels it. In production,
  confirming the pause also approves the unpausing. If the server is down at that time it's missed, and `status` says
  so. The result is in `~/.etl-pause/auto-unpause.log`.
- **`--until` is only a note.** After the `--until` date, `status` says the pause is overdue. With
  `--remind you@berkeley.edu`, the server also mails you at 08:30 each morning from that date (or from the next
  morning, without `--until`).

Before each change it saves the crontab in `~/.etl-pause/`, and it records each change in `~/.etl-pause/history.log`.
If the new crontab doesn't install correctly, it puts the old one back and says so. If it can't, it prints the command
that will.

## What a pause affects

| What | While paused |
|---|---|
| Portals and Solr searches | They keep working, with the data from the last run. Records changed, restricted or unpublished in CollectionSpace since then don't change in search |
| Serena (PAHMA) | Keeps serving from the last list, so an image restricted since then may still be served: use a recall in Serena's admin app if one can't wait. Serena emails RTL Ops daily, from QA and production each: "Today's refresh isn't finished by the deadline" (08:00) and "Serena hasn't had an ETL list update in 24 hours". Tell them first |
| BAMPFA's emailed extract | Not sent |
| Refresh emails to the museums (counts and errors) | Not sent |
| UCJEPS extracts to S3 (Saturday 01:00) | Still sent, but the three `4solr.ucjeps.*` files in them are from the last run |
| UCJEPS archiving (04:01) | Still runs, with metadata from the last run |
| Solr backup to S3 (production, 07:00) | Finds no new files, so there's no backup folder for those days |
| BMU, barcode and hierarchies jobs | Not affected |

Nothing in the ETL reports that it didn't run: its own checks are part of the run. Only Serena's alerts do.

A run of `./oj.pahma.sh` by hand sends Serena a new list, which ends its alerts until the next day.

## Installing it

From the first release that includes it, `redeploy-etl.sh` copies it to `~`. To install it without a deploy, run this
on your Mac, from the root of this repository. It copies an install command to your clipboard:

```bash
{ echo "base64 -d <<'ETLPAUSE' | gunzip > ~/etl-pause.sh && chmod 755 ~/etl-pause.sh && sha256sum ~/etl-pause.sh"; gzip -9c utilities/etl-pause.sh | base64 | fold -w 76; echo; echo ETLPAUSE; } | pbcopy; shasum -a 256 utilities/etl-pause.sh
```

Paste it on the server, as `app_cspace`, and press Return. The two checksums must be the same.

## Pausing without the tool

As `app_cspace`. This backs up the crontab, comments out the line and shows the change. The tool recognizes a pause
made this way and can undo it.

```bash
B=~/crontab.before-pause.$(date +%Y%m%d%H%M%S); crontab -l > "$B" && sed -E '/^[^#].*one_job\.sh/ s/^/#ETL-PAUSED# /' "$B" > ~/crontab.paused && crontab ~/crontab.paused; crontab -l | diff "$B" -
```

To undo it:

```bash
crontab -l | sed 's/^#ETL-PAUSED# //' > ~/crontab.unpaused && crontab ~/crontab.unpaused; crontab -l | grep one_job
```
