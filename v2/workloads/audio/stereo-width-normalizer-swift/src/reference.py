"""Reference scalar mid/side mix with truncation toward zero."""

def truncate(value, divisor):
    return (1 if value >= 0 else -1) * (abs(value) // divisor)

digest = 17
for take in range(19):
    mids, sides = [], []
    for t in range(1536):
        pulse = 7800 if (t + 19 * take) % 47 < 5 else 0
        center = 17 * ((57 * t + 37 * take + 61 * (t // 19)) % 893 - 446)
        differential = 19 * ((31 * t + 73 * take) % 257 - 128)
        mids.append(2 * center + pulse + pulse // 2)
        sides.append(2 * differential + pulse - pulse // 2)
    gain = 1024
    for start in range(0, len(mids), 4):
        frames = list(zip(mids[start:start + 4], sides[start:start + 4]))
        peak = max(1, *(abs(mid) + abs(side) for mid, side in frames))
        desired = min(1024, 22_400_000 // peak)
        gain = (3 * desired + gain) // 4 if desired < gain else (31 * gain + desired) // 32
        width = 672 if peak > 20_000 else 1112
        for mid, side in frames:
            left = 16384 + truncate(gain * mid + width * side, 2048)
            right = 16384 + truncate(gain * mid - width * side, 2048)
            digest = (31 * digest + 3 * left + 7 * right + gain) % 16777213
print(digest)
