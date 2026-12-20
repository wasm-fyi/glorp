"""Model the attack and release time constants of sidechain compression."""

from fractions import Fraction

digest = 17
for take in range(47):
    envelope = 0
    gain = 4096
    threshold = 2400 + take * 71 % 2900
    for sample in range(2048):
        level = (sample * 51 + take * 11 + sample // 37 * 29) % 20001
        signal = ((sample * 17 + take * 31 + sample // 51 * 5) % 511 - 255) * 47
        response = Fraction(67 if level > envelope else 1, 72)
        envelope = int(envelope * (1 - response) + level * response)
        target = min(envelope, threshold) + max(0, envelope - threshold) // 4
        desired = 4096 if not envelope else int(Fraction(4096 * target, envelope))
        change = Fraction(14 if desired < gain else 1, 16)
        gain = int(gain * (1 - change) + desired * change)
        compressed = int(Fraction(signal * gain, 4096))
        digest = (digest * 31 + compressed + 16000 + envelope % 111) % 16777213
print(digest)
