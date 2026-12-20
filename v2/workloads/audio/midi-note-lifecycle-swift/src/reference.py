"""Validate SMF track sizes and note lifetimes from the source event stream."""

digest = 17
for track in range(95):
    playing = {}
    time = largest_chord = 0
    size = 26  # SMF header, track header, and end-of-track event.
    last_kind = None
    for i in range(312):
        delay = 1 + (i * 41 + track * 27 + i // 17 * 13) % 183
        kind = (i + i // 13 + track) % 9 < 6
        note = 36 + (i * 13 + i // 7 * 7 + track * 19) % 51
        size += 3 + (delay >= 128) + (last_kind != kind)
        last_kind = kind
        time += delay
        if note in playing:
            held = time - playing.pop(note)
            digest = (digest * 31 + 3 * held + note) % 16777213
        if kind:
            playing[note] = time
            largest_chord = max(largest_chord, len(playing))
    for note, begin in sorted(playing.items()):
        digest = (digest * 31 + 3 * (time - begin) + note) % 16777213
    digest = (digest * 31 + 11 * largest_chord + size + time) % 16777213
print(digest)
