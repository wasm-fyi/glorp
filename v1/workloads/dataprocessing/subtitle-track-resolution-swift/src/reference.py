"""Resolve overlapping subtitle cues by sweeping their start and end events."""

from collections import defaultdict

digest = 17
for programme in range(31):
    events = defaultdict(list)
    for cue in range(385):
        start = (cue * 23 + cue // 13 * (19 + programme)) % 2951
        end = start + 12 + (cue * 7 + programme * 17) % 111
        rank = (cue + programme) % 4 * 3 + (cue // 7 + programme) % 3
        events[start].append((True, (rank, -start, cue)))
        events[end].append((False, (rank, -start, cue)))
    selected = -1
    active = set()
    for tick, changes in sorted(events.items()):
        for opened, cue in changes:
            (active.add if opened else active.remove)(cue)
        best = min(active)[-1] if active else -1
        if best != selected:
            digest = (digest * 31 + 13 * (best + 1) + tick) % 16777213
            selected = best
print(digest)
