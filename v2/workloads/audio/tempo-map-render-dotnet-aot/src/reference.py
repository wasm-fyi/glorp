"""Reference MIDI timeline integration from complete piecewise tempo intervals."""

from bisect import bisect_right
from itertools import accumulate

checksum = 17
for sequence in range(29):
    start_ticks = [0] + list(accumulate(41 + (151*n + 37*sequence) % 487 for n in range(1, 73)))
    rates = [240000 + (6713*n + 11807*sequence) % 700000 for n in range(73)]
    lengths = [end - begin for begin, end in zip(start_ticks, start_ticks[1:])]
    elapsed = [0] + list(accumulate(length * rate for length, rate in zip(lengths, rates)))
    ticks = accumulate(3 + (17*n + 13*sequence + 31*(n // 21)) % 71 for n in range(369))
    for event, tick in enumerate(ticks):
        segment = bisect_right(start_ticks, tick) - 1
        preciseTime = elapsed[segment] + (tick - start_ticks[segment]) * rates[segment]
        micros, fraction = divmod(preciseTime, 480)
        voice = (31*event + 17*sequence) % 163
        checksum = (31*checksum + micros % 100003 + 7*voice + 13*segment + fraction) % 16777213
print(checksum)
