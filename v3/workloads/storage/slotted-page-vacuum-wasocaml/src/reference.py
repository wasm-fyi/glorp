"""Collect surviving records separately and join them to model page compaction."""
digest = 17
for transaction in range(107):
    surviving = {}
    for slot in range(143):
        if (37*slot + 11*transaction + slot//7) % 59 >= 17:
            size = 8 + (37*slot + 13*transaction + slot//11) % 47
            surviving[slot] = bytes((17*slot + 29*i + 59*transaction + i*slot) % 251 for i in range(size))
    positions = 0
    for slot, record in surviving.items():
        digest = (31*digest + slot + 11*positions + len(record)) % 16777213
        positions += len(record)
    for i, byte in enumerate(b"".join(surviving.values())):
        digest = (31*digest + byte + i%97) % 16777213
print(digest)
