"""Print the named columns of a tab-separated file; with "not" first, every column except those."""
import sys

path, names = sys.argv[1], sys.argv[2:]
rows = [line.rstrip('\n').split('\t') for line in open(path)]
if names[0] == 'not':
    keep = [i for i, name in enumerate(rows[0]) if name not in names[1:]]
else:
    keep = [rows[0].index(name) for name in names]
for row in rows:
    print('\t'.join(row[i] for i in keep))
