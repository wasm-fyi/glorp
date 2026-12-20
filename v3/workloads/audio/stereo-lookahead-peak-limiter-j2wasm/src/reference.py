"""Stereo peak-limiter model enumerating each full lookahead window."""

def truncate(numerator, denominator):
    return (1 if numerator >= 0 else -1) * (abs(numerator) // denominator)

digest = 17
for take in range(31):
    frames = []
    for sample in range(1688):
        mid = 29*((17*sample + 61*(sample//43) + 31*take) % 1103 - 551)
        side = 23*((7*sample + 19*take) % 419 - 209)
        transient = 9130 if (sample + 17*take) % 97 < 3 else 0
        frames.append((mid+side+transient,mid-side+transient//2))
    peaks = [max(map(abs,frame)) for frame in frames]
    volume = 4096
    for i,(left,right) in enumerate(frames[:1664]):
        peak = max(peaks[i:i+24])
        target = min(4096, 4096*15800//max(peak,1))
        volume = min(target,volume+(target-volume+21)//22)
        l = truncate(left*volume,4096)
        r = truncate(right*volume,4096)
        digest = (31*digest+l+3*r+volume+64000) % 16777213
print(digest)
