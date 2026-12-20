"""Check an encoder trace against the legal transitions of its Gray cycle."""

cycle = (0, 1, 3, 2)
edges = {(state, cycle[(i + 1) % 4]): 1 for i, state in enumerate(cycle)}
edges.update({(after, before): -1 for before, after in list(edges)})
physical = count = 4096
previous = invalid = 0
digest = 17
for tick in range(1536):
    physical += 1 if tick % 93 < 49 else -1
    offset = -1 if tick % 43 == 11 else 1 if tick % 107 == 29 else 0
    state = cycle[(physical + offset) % 4]
    count += edges.get((previous, state), 0)
    invalid += previous ^ state == 3
    previous = state
    if tick % 13 == 0:
        digest = (digest * 31 + count + invalid * 3) % 16777213
print((digest * 31 + count + invalid * 7) % 16777213)
