# shellcheck shell=bash
# The textures named by the public 3D models (CSW-1059): read from a stand-in for Serena, then from the cache, then
# with Serena down. Models Serena doesn't serve, errors and files cut short are reported and tried again.
python3 stub_serena.py &
stub=$!
trap 'kill "${stub}" 2>/dev/null' EXIT
for _ in $(seq 50); do [[ -s port.txt ]] && break; sleep 0.1; done
SERENA_BASE_URL="http://127.0.0.1:$(cat port.txt)"
export SERENA_BASE_URL

echo "== first night"
python3 "$REPO/pahma/find3dTextures.py" allmedia.csv textures.tsv cache.json
echo "== second night: only the models not read are asked for again"
python3 "$REPO/pahma/find3dTextures.py" allmedia.csv again.tsv cache.json > /dev/null
cmp textures.tsv again.tsv && echo "the same textures"
sort requests.log | uniq -c | sed 's/^ *//' > requests.txt

kill "${stub}"
wait "${stub}" 2>/dev/null
echo "== Serena down"
python3 "$REPO/pahma/find3dTextures.py" allmedia.csv again.tsv cache.json
cmp textures.tsv again.tsv && echo "the same textures"
echo "== no SERENA_BASE_URL, and no cache"
SERENA_BASE_URL="" python3 "$REPO/pahma/find3dTextures.py" allmedia.csv none.tsv new-cache.json
wc -c < none.tsv | tr -d ' '
python3 "$REPO/pahma/find3dTextures.py" 2> /dev/null || echo "usage: exit $?"
