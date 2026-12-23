"""Find the texture images of PAHMA's public 3D models (Jira CSW-1059).

An X3D file names its texture, the JPEG with the model's surface color, by its address on the image server:
https://webapps.cspace.berkeley.edu/pahma/imageserver/blobs/<blob CSID>/content. Textures aren't approved for the
web, so the public core lists them only through this step (d3_texture_csid_ss), for Serena to serve. PAHMA agreed
to that on December 23, 2026 (Jira MON-120).

Reads the models from Serena's public address, as a visitor's browser does. That needs no login, and Serena serves
only models that are already public. A new model is therefore read the night after Serena first lists it.

Usage: python3 find3dTextures.py <all media csv> <output file> <cache file>

- <all media csv> is 4solr.pahma.allmedia.csv, from mediaAllImages.sql.
- <output file> gets one line per model and texture: model Blob CSID, tab, texture Blob CSID.
- <cache file> (JSON) keeps what each model named, by Blob CSID and MD5, so each file is read once.

Settings, from the environment (pipeline-config.sh):
  SERENA_BASE_URL       Serena's base URL; when empty, only the cache is used
  TEXTURES_MAX_SECONDS  stop reading models after this long (default 600); the rest wait for the next night

A model that can't be read is reported and skipped, and tried again the next night: it never stops the ETL.
Exit status: 0, or 2 for a usage or file error.
"""
import csv
import http.client
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

MODEL_TYPES = {'model/x3d+xml', 'model/x3d-vrml', 'model/x3d+fastinfoset'}  # 3D in mergeObjectsAndMediaPAHMA.py
TEXTURE = re.compile(rb'/pahma/imageserver/blobs/([A-Za-z0-9-]{1,64})/')
CSID = re.compile(r'[A-Za-z0-9-]{1,64}')
OVERLAP = 128  # longer than any match, so an address split between two chunks is still found
CHUNK = 1 << 20
TIMEOUT = 60
MAX_UNREACHABLE = 3  # in a row: then Serena is taken to be down
MAX_REPORTED = 10  # models listed one by one in the log; the last line counts them all
# Serena's WAF refuses a request without a User-Agent
USER_AGENT = 'cspace-solr-ucb-3d-textures/1 (+https://github.com/ets-berkeley-edu/cspace-solr-ucb)'


class NotRead(Exception):
    """A model that Serena answered for, but not with a 3D file."""


class OutOfTime(Exception):
    pass


def public_models(path):
    """The Blob CSID and MD5 of each 3D model approved for the web, once each."""
    models = {}
    with open(path, 'r', encoding='utf-8') as f:
        for i, row in enumerate(csv.reader(f, delimiter='\t', quoting=csv.QUOTE_NONE, quotechar=chr(255))):
            if i == 0 or len(row) != 19:
                continue  # the merge step reports rows of the wrong length
            blob, approved, mimetype, md5 = row[7], row[13], row[17], row[18]
            if mimetype in MODEL_TYPES and approved == 't' and CSID.fullmatch(blob):
                models[blob] = md5
    return models


def textures_in(stream, model, deadline):
    """The Blob CSIDs of the image server addresses in an X3D file, in order, once each."""
    found = []
    tail = b''
    while True:
        if time.monotonic() > deadline:
            raise OutOfTime
        chunk = stream.read(CHUNK)
        if not chunk:
            return found
        data = tail + chunk
        for match in TEXTURE.finditer(data):
            blob = match.group(1).decode('ascii')
            if blob != model and blob not in found:
                found.append(blob)
        tail = data[-OVERLAP:]


def read_model(base_url, model, deadline):
    url = '%s/pahma/imageserver/blobs/%s/content' % (base_url.rstrip('/'), model)
    request = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        # anything Serena won't serve gets its unavailable image, with a 200
        content_type = response.headers.get_content_type()
        if not content_type.startswith('model/'):
            raise NotRead('Serena answered with %s' % content_type)
        expected = response.headers.get('Content-Length')
        found = textures_in(response, model, deadline)
        # read(n) doesn't fail when the connection closes early: a short file must not be cached as complete
        if expected is not None and response.length:
            raise OSError('the file was cut short')
        return found


def load_cache(path):
    try:
        with open(path, 'r', encoding='utf-8') as f:
            cache = json.load(f)
        return {blob: entry for blob, entry in cache.items()
                if isinstance(entry.get('md5'), str) and isinstance(entry.get('textures'), list)}
    except FileNotFoundError:
        return {}
    except (OSError, ValueError, AttributeError) as e:
        print('3D textures: the cache could not be read (%s); reading every model again' % type(e).__name__)
        return {}


def save_cache(cache, path):
    temp = path + '.new'
    with open(temp, 'w', encoding='utf-8') as f:
        json.dump(cache, f, indent=1, sort_keys=True)
        f.write('\n')
    os.replace(temp, path)


def find(models, cache, base_url, max_seconds):
    """What each model names, from the cache or from Serena. Models that couldn't be read are left out."""
    found = {blob: cache[blob] for blob, md5 in models.items() if blob in cache and cache[blob]['md5'] == md5}
    to_read = [blob for blob in sorted(models) if blob not in found]
    deadline = time.monotonic() + max_seconds
    unreachable = 0
    failed = 0

    def report(blob, reason):
        if failed <= MAX_REPORTED:
            print('3D textures: model %s not read: %s' % (blob, reason))

    for n, blob in enumerate(to_read):
        try:
            if not base_url:
                print('3D textures: %d models not read: SERENA_BASE_URL is empty' % (len(to_read) - n))
                break
            if unreachable == MAX_UNREACHABLE:
                print('3D textures: %d more models not read: Serena is not answering' % (len(to_read) - n))
                break
            found[blob] = {'md5': models[blob], 'textures': read_model(base_url, blob, deadline)}
            unreachable = 0
        except OutOfTime:
            print('3D textures: %d models not read: out of time' % (len(to_read) - n))
            break
        except NotRead as e:
            unreachable = 0
            failed += 1
            report(blob, e)
        except (OSError, http.client.HTTPException, ValueError) as e:
            unreachable += 1
            failed += 1
            # only the kind of error: a message could carry the signed address Serena redirects to
            reason = 'HTTP %s' % e.code if isinstance(e, urllib.error.HTTPError) else type(e).__name__
            report(blob, reason)
    return found


def main(argv):
    if len(argv) != 4:
        print('Usage: %s <all media csv> <output file> <cache file>' % os.path.basename(argv[0]), file=sys.stderr)
        return 2
    media, output, cache_file = argv[1:]
    try:
        models = public_models(media)
        found = find(models, load_cache(cache_file), os.environ.get('SERENA_BASE_URL', ''),
                     float(os.environ.get('TEXTURES_MAX_SECONDS') or 600))
        with open(output, 'w', encoding='utf-8') as f:
            for blob in sorted(found):
                for texture in found[blob]['textures']:
                    f.write('%s\t%s\n' % (blob, texture))
        save_cache(found, cache_file)
    except (OSError, ValueError) as e:
        print('3D textures: %s' % e, file=sys.stderr)
        return 2
    for blob in sorted(found):
        if not found[blob]['textures']:
            print('3D textures: model %s names no texture on the image server' % blob)
    print('3D textures: %d public models, %d read, %d textures'
          % (len(models), len(found), len({t for entry in found.values() for t in entry['textures']})))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
