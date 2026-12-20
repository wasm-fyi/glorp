"""Compute the union of ancestors of changed tiles at every frame."""

digest = 17
for scene in range(29):
    for frame in range(1, 87):
        points = {((change * 71 + frame * 17 + scene * 31) % 64,
                   (change * 11 + frame * 41 + scene * 23) % 64)
                  for change in range(42)}
        dirty = 0
        base = 0
        for level in range(1, 7):
            dimension = 64 >> level
            parents = {(x >> level, y >> level) for x, y in points}
            dirty += sum(1 + (base + y * dimension + x) % 31 for x, y in parents)
            base += dimension * dimension
        digest = (digest * 31 + 13 * dirty + frame) % 16777213
print(digest)
