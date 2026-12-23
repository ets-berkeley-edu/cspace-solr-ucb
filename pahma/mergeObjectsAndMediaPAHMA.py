import sys, csv
from collections import defaultdict

count = defaultdict(int)
delim = '\t'

blobs = defaultdict()
seen = defaultdict()
# the Media CSID for each Blob CSID, for blobmedia_ss (CSW-1027): the first Media record seen for the Blob,
# so a Blob gets the same Media CSID in every document
media_of_blob = {}

# these are the csid and md5 key of the "restricted media" image in PAHMA's production binary repo
# probably they should not be hardcoded; but I'm not sure how they should be obtained...
restricted_csid = '59a733dd-d641-4e1a-8552'
restricted_md5 = '44f1c5b4d03a07832c32ccce289268ba'

mimetypes = {'application/pdf': 'document',
             'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'document',
             'audio/mpeg': 'audio',
             'audio/aac': 'audio',
             'audio/x-wav': 'audio',
             'image/jpeg': 'image',
             'image/photoshop': 'document',
             'image/png': 'image',
             'image/tiff': 'image',
             'image/x-adobe-dng': 'document',
             'image/x-nikon-nef': 'document',
             'model/x3d+xml': '3D',
             'model/x3d-vrml': '3D',
             'model/x3d+fastinfoset': '3D',
             'video/mp4': 'video'}

runtype = sys.argv[3]  # generate media for public or internal

# the textures each 3D model names (CSW-1059), from find3dTextures.py: optional, and only for the public core
textures_of_model = defaultdict(list)
if runtype == 'public' and len(sys.argv) > 5:
    with open(sys.argv[5], 'r') as TEXTURES:
        for model, texture in csv.reader(TEXTURES, delimiter=delim):
            textures_of_model[model].append(texture)
all_textures = {texture for textures in textures_of_model.values() for texture in textures}
media_of_texture = {}  # texture -> its Media CSID: the first Media record seen for it, as in media_of_blob
objects_of_texture = defaultdict(set)  # texture -> the objects it, or a model that names it, is related to
withheld_textures = set()

# nb: these indexes are all offest by 2 -- the list they are used in is sliced
fcpcol = 39
contextofusecol = 13
objectnamecol = 8
objectlegacydeptcol = 2


def blobmedia(object_blobs):
    """blobmedia_ss for one document (CSW-1027): '<blob CSID>:<media CSID>' for each Blob in its Blob fields
    (blob_ss, card_ss, primaryimage_s, video_csid_ss, audio_csid_ss, d3_csid_ss, d3_texture_csid_ss), once each.
    The placeholder image never carries a Media CSID: it stands in for restricted media."""
    pairs = []
    seen_blobs = set()
    for column in ['images', 'legacy documentation', 'primary', 'video_csids', 'audio_csids', '3D_csids', '3D_textures']:
        for blobcsid in object_blobs[column]:
            if blobcsid == '' or blobcsid in seen_blobs:
                continue
            seen_blobs.add(blobcsid)
            mediacsid = '' if blobcsid == restricted_csid else media_of_blob.get(blobcsid) or media_of_texture.get(blobcsid, '')
            pairs.append('%s:%s' % (blobcsid, mediacsid))
    return '|'.join(pairs)


def check(string_to_check, pattern):
    if str(pattern).lower() in str(string_to_check).lower():
        return True
    else:
        return False


def withheld(line):
    """Whether the images of the object in this metadata row are withheld from the public core."""
    rest = line[2:]
    # for US sites...
    if not check(rest[fcpcol], 'United States'):
        return False
    line_as_string = ' '.join(line)
    # if context of use field contains the word burial
    # if object name contains something like "charm stone"
    # belt-and-suspenders: restrict if 'human remains' or charmstone or NAGPRA appear anywhere...
    return check(rest[contextofusecol], 'burial') or \
        check(rest[objectnamecol], 'charm stone') or check(rest[objectnamecol], 'charmstone') or \
        check(rest[objectlegacydeptcol], 'Associated Funerary Objects') or \
        check(line_as_string, 'Human Remains') or \
        check(line_as_string, 'charm stone') or check(line_as_string, 'charmstone') or \
        check(line_as_string, 'Associated Funerary Objects')


def object_textures(object_blobs):
    """The textures of an object's public 3D models, in order, once each: only images, and never a withheld one."""
    textures = []
    for model in object_blobs['3D_csids']:
        for texture in textures_of_model.get(model, []):
            if texture in media_of_texture and texture not in withheld_textures and texture not in textures:
                textures.append(texture)
    return textures


writer = csv.writer(open(sys.argv[4], "w"), delimiter=delim, quoting=csv.QUOTE_NONE, quotechar=chr(255), escapechar='\\')

with open(sys.argv[1], 'r') as MEDIA:
    reader = csv.reader(MEDIA, delimiter=delim, quoting=csv.QUOTE_NONE, quotechar=chr(255))
    for row in reader:

        count['media'] += 1

        # skip header row
        if count['media'] == 1:
            continue

        if len(row) != 19:
            print('expected 19 columns:')
            print(row)
            count['skipped media (invalid row)'] += 1
            continue
        (objectcsid, objectnumber, mediacsid, description, name, creatorrefname, creator, blobcsid, copyrightstatement,
         identificationnumber, rightsholderrefname, rightsholder, contributor, approvedforweb, pahmatmslegacydepartment,
         objectstatus, primarydisplay, mimetype, md5) = row
        count['primary display %s' % primarydisplay] += 1
        count['mimetype %s' % mimetype] += 1
        if mimetype in mimetypes:
            media_available = mimetypes[mimetype]
        else:
            media_available = 'other media'

        if media_available == 'image':
            media_type = 'images'
        else:
            media_type = 'other media'
        # mark catalog card and ledger pages images as legacy documentation
        if check(description, 'catalog card') or check(description, 'HSR Datasheet'): media_type = 'legacy documentation'
        if check(description, 'Index') or check(description, 'Ledger'): media_type = 'legacy documentation'
        if check(name, 'Ledger'): media_type = 'legacy documentation'
        ispublic = 'public'
        if check(objectstatus, 'culturally') and media_type != 'legacy documentation': ispublic = 'notpublic'
        # NB: the test 'burial' in context of use occurs below -- we only mask if the FCP is in North America
        if not (approvedforweb == 't'): ispublic = 'notpublic'
        if media_type == 'legacy documentation':
            media_available = media_type
        count[media_type] += 1
        count[ispublic] += 1
        count['media available %s' % media_available] += 1

        if not objectcsid in blobs:
            blobs[objectcsid] = defaultdict(int)
            blobs[objectcsid]['legacy documentation'] = []
            blobs[objectcsid]['images'] = []
            blobs[objectcsid]['legacy documentation md5s'] = []
            blobs[objectcsid]['image_md5s'] = []
            blobs[objectcsid]['type'] = []
            blobs[objectcsid]['restrictions'] = []
            blobs[objectcsid]['video_csids'] = []
            blobs[objectcsid]['video_md5s'] = []
            blobs[objectcsid]['video_mimetypes'] = []
            blobs[objectcsid]['audio_csids'] = []
            blobs[objectcsid]['audio_md5s'] = []
            blobs[objectcsid]['audio_mimetypes'] = []
            blobs[objectcsid]['3D_csids'] = []
            blobs[objectcsid]['3D_md5s'] = []
            blobs[objectcsid]['3D_mimetypes'] = []
            blobs[objectcsid]['3D_textures'] = []
            blobs[objectcsid]['media_available'] = []
            blobs[objectcsid]['mimetypes'] = []
            blobs[objectcsid]['primary'] = ''
            blobs[objectcsid]['primary_md5'] = ''

        if blobcsid in all_textures:
            objects_of_texture[blobcsid].add(objectcsid)
            if check(objectstatus, 'culturally'):
                withheld_textures.add(blobcsid)
            if mimetype.startswith('image/'):
                media_of_texture.setdefault(blobcsid, mediacsid)

        # every object a model is related to counts, even one the model isn't public for
        for texture in textures_of_model.get(blobcsid, []):
            objects_of_texture[texture].add(objectcsid)
            if check(objectstatus, 'culturally'):
                withheld_textures.add(texture)

        # if this run is to generate the public datastore, use the restricted image if this blob is restricted.
        if runtype == 'public' and ispublic != 'public':
            blobcsid = restricted_csid
            md5 = restricted_md5

        if blobcsid not in media_of_blob:
            media_of_blob[blobcsid] = mediacsid

        if not check(blobs[objectcsid]['mimetypes'], mimetype):
            blobs[objectcsid]['mimetypes'].append(mimetype)

        if not check(blobs[objectcsid]['media_available'], media_available):
            if ispublic == 'public':
                blobs[objectcsid]['media_available'].append(media_available)

        if media_available in ['audio', 'video', '3D']:
            if ispublic == 'public':
                blobs[objectcsid]['%s_csids' % media_available].append(blobcsid)
                blobs[objectcsid]['%s_md5s' % media_available].append(md5)
                blobs[objectcsid]['%s_mimetypes' % media_available].append(mimetype)

        elif media_type == 'legacy documentation':
            blobs[objectcsid]['legacy documentation'].append(blobcsid)
            blobs[objectcsid]['legacy documentation md5s'].append(md5)

        elif media_type == 'images':
            # add this blob to the list of blobs, unless we somehow already have it (no dups allowed!)
            if not check(blobs[objectcsid]['images'], blobcsid):
                blobs[objectcsid]['hasimages'] = 'yes'
                # put primary images first
                if primarydisplay == 't':
                    blobs[objectcsid]['images'].insert(0, blobcsid)
                    blobs[objectcsid]['image_md5s'].insert(0, md5)
                    blobs[objectcsid]['primary'] = [blobcsid]
                    blobs[objectcsid]['primary_md5'] = [md5]

                else:
                    blobs[objectcsid]['images'].append(blobcsid)
                    blobs[objectcsid]['image_md5s'].append(md5)

        if not check(blobs[objectcsid]['type'], media_type): blobs[objectcsid]['type'].append(media_type)
        if not check(blobs[objectcsid]['restrictions'], ispublic): blobs[objectcsid]['restrictions'].append(ispublic)

# A texture is left out of the public core when the images of any object it belongs to are withheld (CSW-1059):
# an object related to a model that names it, public or not, or to its own Media record. An object that isn't in the public
# core counts too: this script can't tell why it was left out.
if all_textures:
    textures_of_object = defaultdict(set)
    for texture, objectcsids in objects_of_texture.items():
        for objectcsid in objectcsids:
            textures_of_object[objectcsid].add(texture)
    with open(sys.argv[2], 'r') as METADATA:
        for line in csv.reader(METADATA, delimiter=delim, quoting=csv.QUOTE_NONE, quotechar=chr(255)):
            if line[1] in textures_of_object and not withheld(line):
                del textures_of_object[line[1]]
    withheld_textures.update(*textures_of_object.values())
    count['3D textures'] = len(all_textures)
    count['3D textures withheld'] = len(withheld_textures)
    for texture in sorted(withheld_textures):
        print('3D texture %s left out: the images of an object it belongs to are withheld, or the object is not in the public core' % texture)
    for texture in sorted(all_textures - set(media_of_texture)):
        count['3D textures without an image Media record'] += 1
        print('3D texture %s left out: no image Media record related to an object' % texture)

# die "couldn't open metadata file sys.arg[1]"

with open(sys.argv[2], 'r') as METADATA:
    reader = csv.reader(METADATA, delimiter=delim, quoting=csv.QUOTE_NONE, quotechar=chr(255))
    for line in reader:
        id = line[0]
        objectcsid = line[1]
        rest = line[2:]
        if objectcsid == '':
            print("objectcsid is blank: ")
            continue
        # handle header line
        if id == 'id':
            header = line + u'blob_ss,blob_md5_ss,card_ss,card_md5_ss,primaryimage_s,primaryimage_md5_s,imagetype_ss,restrictions_ss,hasimages_s,video_csid_ss,video_md5_ss,video_mimetype_ss,audio_csid_ss,audio_md5_ss,audio_mimetype_ss,d3_csid_ss,d3_md5_ss,d3_mimetype_ss,media_available_ss,mimetypes_ss,blobmedia_ss'.split(',')
            if runtype == 'public':
                header.append('d3_texture_csid_ss')
            writer.writerow(header)
            continue
        count['metadata'] += 1
        mediablobs = line
        if objectcsid in blobs:
            if runtype == 'public':
                # if the *object* is one of the restricted type, remove *all* image media, and use the placeholder
                if blobs[objectcsid]['images'] != [] and withheld(line):
                    blobs[objectcsid]['images'] = [ restricted_csid ]
                    blobs[objectcsid]['image_md5s'] = [ restricted_md5 ]
                    # the primary image is one of those images: it gets the placeholder too
                    if blobs[objectcsid]['primary']:
                        blobs[objectcsid]['primary'] = [ restricted_csid ]
                        blobs[objectcsid]['primary_md5'] = [ restricted_md5 ]
                blobs[objectcsid]['3D_textures'] = object_textures(blobs[objectcsid])

            # insert list of blobs, etc. as final columns
            if not blobs[objectcsid]['hasimages'] == 'yes': blobs[objectcsid]['hasimages'] = 'no'
            count['hasimages: %s' % blobs[objectcsid]['hasimages']] += 1
            # TODO: fix the type of this field -- it shouldn't have to be a list
            blobs[objectcsid]['hasimages'] = [blobs[objectcsid]['hasimages']]
            # if the object has 3D media, remove any placeholder image that might be been inserted:
            # the texture files for 3D media are of course unpublished, but should not trigger a placeholder
            # HOWEVER, if said object is itself restricted, leave things as they are: there should be a placeholder
            # TODO: but figure out how to distinguish texture images and other images: if the only
            # TODO: images are texture images, we SHOULD eliminate the placeholder!
            if blobs[objectcsid]['3D_csids'] != []:
                blobs[objectcsid]['image_md5s'] = [i for i in blobs[objectcsid]['image_md5s'] if i != restricted_md5]
                blobs[objectcsid]['images'] = [i for i in blobs[objectcsid]['images'] if i != restricted_csid]
            for column in 'images,image_md5s,legacy documentation,legacy documentation md5s,primary,primary_md5,type,restrictions,hasimages,video_csids,video_md5s,video_mimetypes,audio_csids,audio_md5s,audio_mimetypes,3D_csids,3D_md5s,3D_mimetypes,media_available,mimetypes'.split(','):
                mediablobs.append('|'.join(blobs[objectcsid][column]))
            mediablobs.append(blobmedia(blobs[objectcsid]))
            if runtype == 'public':
                mediablobs.append('|'.join(blobs[objectcsid]['3D_textures']))

            count['object type: ' + ','.join(sorted(blobs[objectcsid]['type']))] += 1
            count['object restrictions: ' + ','.join(sorted(blobs[objectcsid]['restrictions']))] += 1
            count['matched: yes'] += 1
        else:
            count['matched: no'] += 1
            count['hasimages: no'] += 1
            mediablobs += [u''] * 7
            mediablobs += [u'public']
            mediablobs += [u'no']
            mediablobs += [u''] * 11
            mediablobs += [u'']  # blobmedia_ss
            if runtype == 'public':
                mediablobs += [u'']  # d3_texture_csid_ss

        for i, m in enumerate(mediablobs):
            if type(m) == type(0):
                count['repaired'] += 1
                mediablobs[i] = str(m)

        writer.writerow(mediablobs)

for s in sorted(count.keys()):
    print("%s: %s" % (s, count[s]))
