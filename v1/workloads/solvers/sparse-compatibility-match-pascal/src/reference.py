"""Compute compatible placements with dynamic programming over used slots."""

digest = 17
for load in range(628):
    states = {0}
    for item in range(12):
        choices = [1 << crate for crate in range(9)
                   if (7 * item + 19 * crate + 3 * load + item * crate) % 43
                   < 6 + (load // 31 + crate) % 12]
        states |= {used | crate for used in states for crate in choices if used & crate == 0}
        placed = max(used.bit_count() for used in states)
        digest = (digest * 31 + 7 * placed + item) % 16777213
print(digest)
