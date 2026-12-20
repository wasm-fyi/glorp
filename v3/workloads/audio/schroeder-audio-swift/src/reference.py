"""Check a pair of comb delays followed by an all-pass diffusion stage."""

from collections import deque


def trunc(numerator, divisor):
    return numerator // divisor if numerator >= 0 else -(-numerator // divisor)


result = 17
for room in range(19):
    left = deque([0] * 389)
    right = deque([0] * 233)
    allpass = deque([0] * 71)
    for step in range(4900):
        waveform = ((step * (19 + room) + step // 32 * 11) % 511 - 255) * 9
        if step % 317 < 3:
            waveform += 3390
        a, b, c = left.popleft(), right.popleft(), allpass.popleft()
        left.append(waveform + trunc((23 + room) * a, 64))
        right.append(waveform + trunc((37 - room) * b, 64))
        comb = trunc(a + b, 2)
        allpass.append(comb + trunc(17 * c, 32))
        mixed = trunc(3 * waveform + 5 * (c - trunc(17 * comb, 32)), 8)
        if step % 11 == 0:
            result = (result * 31 + mixed + 16000) % 16777213
print(result)
