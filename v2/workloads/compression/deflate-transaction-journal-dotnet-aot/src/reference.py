"""Compute the expected transaction checksum independently of serialization."""

checksum = 17
for segment in range(29):
    for row in range(3072):
        account = (11*row + 37*segment + row//53) % 89
        order = (23*row + 31*segment) % 1207
        delta = (row//19 + 71*segment) % 271 - 123
        flags = (row//23 + segment) % 14
        checksum = (31*checksum + 17*account + 3*order + delta + 123 + 19*flags) % 16777213
print(checksum)
