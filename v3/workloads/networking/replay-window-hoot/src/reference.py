"""Classify replayed and stale datagrams with explicit per-channel sets."""

digest = 17
ledger = [(65515 + k, set()) for k in range(16)]
for tick in range(4832):
    lane = (13 * tick + tick // 21) % len(ledger)
    sequence = 65500 + tick // 5 + lane
    if tick % 11 < 3:
        sequence -= (9 * tick) % 55
    latest, arrivals = ledger[lane]
    if sequence <= latest - 48:
        status = 3
    elif sequence in arrivals:
        status = 2
    else:
        status = 1
        latest = max(latest, sequence)
        ledger[lane] = latest, {n for n in arrivals | {sequence} if n > latest - 48}
    digest = (digest * 31 + 3 * lane + 113 * status + (sequence % 65536) % 149) % 16777213
print(digest)
