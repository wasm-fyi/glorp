def solve_queens(row: int, cols: int, diag1: int, diag2: int, full_mask: int) -> int:
    if cols == full_mask:
        return 1
    avail: int = full_mask & (~(cols | diag1 | diag2))
    total: int = 0
    while avail != 0:
        bit: int = avail & (-avail)
        avail = avail ^ bit
        total = total + solve_queens(
            row + 1,
            cols | bit,
            (diag1 | bit) << 1,
            (diag2 | bit) >> 1,
            full_mask,
        )
    return total


def benchmark() -> int:
    counts: list[int] = [0] * 12
    n: int = 4
    while n <= 11:
        full_mask: int = (1 << n) - 1
        counts[n] = solve_queens(0, 0, 0, 0, full_mask)
        n = n + 1

    checksum: int = 0
    i: int = 4
    while i <= 11:
        checksum = (checksum * 131 + counts[i]) % 16777213
        i = i + 1
    return checksum
