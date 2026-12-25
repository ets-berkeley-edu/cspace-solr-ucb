# shellcheck shell=bash
# solrETL-public.sh and solrETL-internal.sh from extract to Solr file, with stand-ins for psql and the post to Solr.
# They share mergeObjectsAndMedia.pl but each makes its own header, so this checks that every value is under its own
# name: blob_ss is column 43 in both (post_to_solr.sh counts it there), blobmedia_ss is in the public file only
# (CSW-1067), and the computed _i columns come last.

mkdir -p bin home/solrdatasources
cp -R "$REPO/bampfa" "$REPO/common" home/solrdatasources/
cat > home/pipeline-config.sh <<'CONFIG'
export BAMPFA_SERVER="db.example.edu port=5432"
export BAMPFA_USER="reader_bampfa"
export BAMPFA_CONTACT="bampfa-contact@example.edu"
CONFIG

# psql stand-in: writes the file for the query it is given, with @@ between the rows, as -R"@@" does
cat > bin/psql <<'STUB'
#!/usr/bin/env python3
import os
import sys
query = sys.argv[sys.argv.index('-f') + 1]
out = sys.argv[sys.argv.index('-o') + 1]
if query.startswith('metadata_'):
    names = ['objectcsid'] + ['c%d' % n for n in range(2, 42)]
    names[25] = 'datemadestart_dt'
    names[30] = 'materials_ss'
    rows = [names]
    for n in (1, 2):
        row = ['csid-00%d' % n] + ['v%d' % c for c in range(2, 42)]
        row[20] = '1950'
        row[25] = '1950-01-01T00:00:00Z'
        rows.append(row)
elif query.startswith('media_'):
    rows = [['objectcsid', 'objectnumber', 'mediacsid', 'description', 'name', 'creatorrefname', 'creator', 'blobcsid']]
    rows += [['csid-001', 'n', 'media-a', 'd', 'f', 'r', 'c', 'blob-a'],
             ['csid-001', 'n', 'media-b', 'd', 'f', 'r', 'c', 'blob-b']]
else:
    rows = [['blobcsid']]
with open(os.path.join(os.getcwd(), out), 'w') as f:
    f.write('@@'.join('\t'.join(row) for row in rows) + '@@')
STUB
printf '#!/bin/sh\nexit 0\n' > home/solrdatasources/common/check_space.sh
# shellcheck disable=SC2016  # expanded by the stand-in, not here
printf '#!/bin/sh\necho "$1 $2 blob column $5" >> "$HOME/posts.txt"\n' > home/solrdatasources/common/post_to_solr.sh
chmod +x bin/psql home/solrdatasources/common/*.sh

for core in public internal; do
  PATH="${PWD}/bin:${PATH}" HOME="${PWD}/home" bash "home/solrdatasources/bampfa/solrETL-${core}.sh" bampfa > "${core}.log" 2>&1
  echo "== ${core}: each document from column 42 on, with the field names"
  python3 - "home/solrdatasources/bampfa/4solr.bampfa.${core}.csv" <<'SHOW'
import sys
header, *rows = [line.rstrip('\r\n').split('\t') for line in open(sys.argv[1])]
for row in rows:
    print(row[0], 'cells match the header' if len(row) == len(header) else 'CELLS DO NOT MATCH THE HEADER')
    for n in range(41, max(len(header), len(row))):
        print('  %d %s = %s' % (n + 1, header[n] if n < len(header) else '?', row[n] if n < len(row) else '?'))
SHOW
done
cat home/posts.txt
