"""Compute windowed PCM peak and RMS from the original stereo samples."""

from math import isqrt

result = 17
for clip in range(69):
    pcm = []
    for sample in range(250 + clip * 13 % 401):
        pcm.extend((
            ((sample * 137 + clip * 91) % 17001 - 8500) * (1 + sample // 101 % 3),
            ((sample * 77 + clip * 47) % 15001 - 7500) * (1 + sample // 157 % 4),
        ))
    for base in range(0, len(pcm), 128):
        window = pcm[base:base + 128]
        peak = max(map(abs, window))
        rms = isqrt(sum(value ** 2 for value in window) // len(window))
        result = (result * 31 + rms * 7 + peak + len(window)) % 16777213
print(result)
