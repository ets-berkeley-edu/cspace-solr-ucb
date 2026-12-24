#!/usr/bin/env bash
#
# regenerate the cache (names.pickle) of GBIF parsed name parts from scratch
#
# invoke as: ./generate.sh
#
# takes 8-10 hours. progress is saved after every 500 names in names.new.pickle;
# if the run fails, just invoke it again and it will pick up where it left off.
# the existing names.pickle is not touched until the new one is complete.
#
source "${HOME}/pipeline-config.sh"
set -eo pipefail
: "${SOLR_CACHE_DIR:?SOLR_CACHE_DIR is not set}"

cd "${HOME}/solrdatasources/botgarden/gbif"

# get the unique determinations from the previous night's extract
gunzip -c "${SOLR_CACHE_DIR}/4solr.botgarden.public.csv.gz" |
  awk -F'\t' '
    NR == 1 { for (i = 1; i <= NF; i++) if ($i == "determination_s") c = i
              if (!c) { print "determination_s column not found" > "/dev/stderr"; exit 1 }
              next }
    $c != "" { print $c }' |
  LC_ALL=C sort -u > scinames.csv
[[ -s scinames.csv ]] || { echo "no names found in extract" >&2; exit 1; }

# look up the names in GBIF, 500 at a time
rm -f scinames.part.*
split -l 500 scinames.csv scinames.part.
for part in scinames.part.*; do
  python3 parseAndInsertGBIFparts.py "${part}" /dev/null names.new.pickle 0
done
rm -f scinames.part.* scinames.csv

# swap in the new pickle, keeping the old one, and copy it to the solr cache
if [[ -e names.pickle ]]; then cp names.pickle names.pickle.bak; fi
mv names.new.pickle names.pickle
cp names.pickle "${SOLR_CACHE_DIR}/names.pickle"
