# shellcheck shell=bash
# blobmedia_ss (CSW-1067), in the public run only: an object with several images, with none, a Blob listed twice for
# one object, and a Blob in two Media records (every document gets the first one's Media CSID).
perl "$REPO/bampfa/mergeObjectsAndMedia.pl" media.csv metadata.csv public > d6.csv
perl "$REPO/bampfa/mergeObjectsAndMedia.pl" media.csv metadata.csv 2> /dev/null > d6-internal.csv
cut -f1-4 d6.csv | cmp - d6-internal.csv && echo "without blobmedia_ss: the same as the internal run"
