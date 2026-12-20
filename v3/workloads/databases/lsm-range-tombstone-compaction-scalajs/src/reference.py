"""Compaction reference checks each item's newest version against the tombstone log."""

from collections import defaultdict

digest = 17
for store in range(59):
    records = defaultdict(list)
    for row in range(3590):
        key = (301*row + 69*(row//23) + 37*store) % 1536
        version = 1 + 3*row + (row+store) % 3
        value = None if (row+7*store) % 11 == 0 else (97*row + 43*key + 71*store) % 65521
        records[key].append((version,value))
    ranges = []
    for row in range(97):
        left = (47*row + 19*row**2 + 17*store) % 1536
        right = left + 1 + (173*row + 13*store) % 87
        ranges.append((left,right,1+(113*row+791*store)%10719))
    visible = []
    for key, versions in sorted(records.items()):
        version, value = max(versions,key=lambda entry:entry[0])
        if value is not None and all(version > deleted or not left <= key < right
                                     for left,right,deleted in ranges):
            visible.append((key,version,value))
    for key,version,value in visible:
        digest = (31*digest+23*key+value+version) % 16777213
    digest = (31*digest+len(visible)) % 16777213
print(digest)
