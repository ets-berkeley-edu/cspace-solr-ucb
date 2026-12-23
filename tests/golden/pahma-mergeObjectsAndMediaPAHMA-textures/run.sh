# shellcheck shell=bash
# d3_texture_csid_ss (CSW-1059): which of the textures named by 3D models reach the public core. The objects: 31 with
# an unapproved photo too, 32 with two textures (one approved), 33 a US burial, 34 sharing a model with a US burial (35),
# 36 a texture with no Media record, 37 a texture also related to an object not in the core, 38 a model that isn't
# approved, 39 a model naming a PDF, 40 culturally affiliated, 41 sharing 31's texture, 42 no media,
# 43 sharing a model with a culturally affiliated object (44), 45 sharing one with a US burial (46) that it isn't approved for.
merge() { python3 "$REPO/pahma/mergeObjectsAndMediaPAHMA.py" allmedia.csv temp.public.csv "$@"; }
merge public d6a.csv 3dtextures.tsv > public.txt
grep '^3D' public.txt
python3 columns.py d6a.csv objectcsid blob_ss d3_csid_ss d3_texture_csid_ss blobmedia_ss > textures.txt

# without textures, the public core's other fields are the same
merge public none.csv > /dev/null
python3 columns.py d6a.csv not d3_texture_csid_ss blobmedia_ss > with.txt
python3 columns.py none.csv not d3_texture_csid_ss blobmedia_ss > without.txt
cmp with.txt without.txt && echo "the other fields are the same without textures"

# the internal core never gets the field
merge internal d6b.csv 3dtextures.tsv > /dev/null
merge internal d6b-none.csv > /dev/null
cmp d6b.csv d6b-none.csv && echo "the internal core is the same with and without textures"
