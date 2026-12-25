# shellcheck shell=bash
# Restricted accessions lose their coordinates, garden bed and verbatim place in the public file; the others keep
# theirs. Columns are found by name, and a missing column or a row that doesn't match the header stops the refresh.
hide="$REPO/botgarden/hideRestrictedLocations.pl"
perl "${hide}" header.csv metadata.csv > out.csv

echo "== the columns in another order: the same values are hidden"
reverse() { perl -ne 's/[\r\n]+$//; print join("\t", reverse split(/\t/, $_, -1)) . "\n"' "$1"; }
{ printf 'blob_ss\t'; perl -pe 's/\tblob_ss$//' header.csv; } > names.csv
reverse names.csv > header.reversed.csv
reverse metadata.csv > metadata.reversed.csv
perl "${hide}" header.reversed.csv metadata.reversed.csv > out.reversed.csv 2> /dev/null
reverse out.reversed.csv | cmp - <(perl -pe 's/\r//' out.csv) && echo "same"

for name in accessrestrictions_s latitude_f longitude_f latlong_p trscoordinates_s; do
  echo "== no ${name} column"
  sed "s/${name}/other_${name}/" header.csv > header.missing.csv
  perl "${hide}" header.missing.csv metadata.csv 2>&1 || echo "stopped"
done
echo "== a row that doesn't match the header"
printf 'only\tthree\tcells\n' > short.csv
perl "${hide}" header.csv short.csv 2>&1 || echo "stopped"
echo "== no metadata file"
perl "${hide}" header.csv none.csv 2>&1 || echo "stopped"
